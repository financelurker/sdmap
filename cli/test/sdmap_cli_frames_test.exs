# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCliFramesTest.Connector do
  @moduledoc false
  @behaviour SdmapSdk.Connector

  @impl true
  def type, do: "frames"
  @impl true
  def sdk_version, do: "0.1.0"
  @impl true
  def validate_options(_), do: :ok

  @impl true
  def acquire(_source),
    do: {:ok, [%SdmapSdk.Item{key: "a", content: {:binary, ""}, origin: "test", revision: "1"}]}
end

defmodule SdmapCliFramesTest.Analyzer do
  @moduledoc false
  @behaviour SdmapSdk.Analyzer

  alias SdmapSdk.{Analyzer.Contribution, Aspect, Element, Link}

  @impl true
  def type, do: "frames"
  @impl true
  def sdk_version, do: "0.1.0"
  @impl true
  def validate_options(_), do: :ok
  @impl true
  def requires, do: []
  @impl true
  def reads, do: []
  @impl true
  def provides,
    do:
      ~w(artifact unit function component calls implements represents injects writes intercepts dataset)

  @impl true
  def applies?(_input), do: true

  # Shop.run() calls Rate.of(), which Fixed and Daily implement, and
  # Store.save(), which nothing implements. Audit.log() intercepts
  # Daily.of() and Store.save(). Shop.adopt() calls find() of
  # Finder on the bean Pets, which runs the code of PetsCode, a bean too.
  # Shop.close() and Shop.check() call Vault.shut() and Vault.lock(), then
  # Vault.leave(). Audit.deny(), which always throws, intercepts shut(), and
  # maybe lock(). Shop.open() calls Vault.turn(), before which Fixed.mark(),
  # which writes pets, and Daily.note() run.
  @impl true
  def analyze(_input) do
    artifact = Element.new("artifact", "app", "shop", name: "shop")

    fields = %{"Shop" => [%{"name" => "pets", "type" => "p.Pets"}]}

    [shop, rate, fixed, daily, store, audit, finder, pets, code, vault] =
      classes =
      for n <- ~w(Shop Rate Fixed Daily Store Audit Finder Pets PetsCode Vault),
          do:
            Element.new("unit", "app", "p." <> n,
              name: n,
              parent: artifact.id,
              attributes: %{"kind" => "class", "fields" => fields[n] || []}
            )

    of = method(rate, "of", %{"access" => ["abstract"]})
    save = method(store, "save", %{"access" => ["abstract"]})
    [in_fixed, in_daily] = methods = for c <- [fixed, daily], do: method(c, "of", %{})
    log = method(audit, "log", %{})
    call = &%{"kind" => "call", "method" => &1.key, "dispatch" => true}

    run = method(shop, "run", flow([call.(of), call.(save)]))

    find = method(finder, "find", %{"access" => ["abstract"]})
    in_code = method(code, "find", %{})
    on_bean = %{"receiver" => pets.key, "on" => %{"field" => "pets", "of" => %{"this" => true}}}
    adopt = method(shop, "adopt", flow([Map.merge(call.(find), on_bean)]))

    [shut, lock, leave] = for n <- ~w(shut lock leave), do: method(vault, n, flow([]))

    [close, check] =
      callers =
      for {n, m} <- [{"close", shut}, {"check", lock}],
          do: method(shop, n, flow([plain(m), plain(leave)]))

    turn = method(vault, "turn", flow([]))
    open = method(shop, "open", flow([plain(turn)]))
    mark = method(fixed, "mark", flow([]))
    note = method(daily, "note", flow([]))

    deny = method(audit, "deny", flow([%{"kind" => "throw"}], 0))

    table =
      Element.new("dataset", "app", "sql pets",
        name: "pets",
        attributes: %{"contract" => SdmapSpec.Contract.attribute("data", "sql", nil, "pets")}
      )

    [bean, other] = beans = for c <- [pets, code], do: Element.new("component", "app", c.key)

    {:ok,
     %Contribution{
       elements:
         [turn, open, mark, note] ++
           [artifact, of, save, log, run, find, in_code, adopt, table, shut, lock, leave, deny] ++
           callers ++
           methods ++ classes ++ beans,
       links: [
         Link.new("calls", close.id, shut.id, %{"order" => 0}),
         Link.new("calls", close.id, leave.id, %{"order" => 1}),
         Link.new("calls", check.id, lock.id, %{"order" => 0}),
         Link.new("calls", check.id, leave.id, %{"order" => 1}),
         Link.new("writes", leave.id, table.id),
         Link.new("calls", open.id, turn.id, %{"order" => 0}),
         Link.new("writes", mark.id, table.id),
         Aspect.intercepts(mark.id, turn.id, phase: "before", mechanism: "weaving"),
         Aspect.intercepts(note.id, turn.id, phase: "before", mechanism: "weaving"),
         Aspect.intercepts(deny.id, shut.id,
           phase: "before",
           mechanism: "weaving",
           proceeds: "never"
         ),
         Aspect.intercepts(deny.id, lock.id,
           phase: "before",
           mechanism: "weaving",
           heuristic: true
         ),
         Link.new("calls", run.id, of.id, %{"order" => 0, "dispatch" => true}),
         Link.new("calls", run.id, save.id, %{"order" => 1, "dispatch" => true}),
         Link.new("implements", in_fixed.id, of.id),
         Link.new("implements", in_daily.id, of.id),
         Link.new("calls", adopt.id, find.id, %{"order" => 0, "dispatch" => true}),
         Link.new("implements", in_code.id, find.id),
         Link.new("injects", shop.id, pets.id, %{
           "points" => [%{"field" => "pets", "beans" => [pets.key]}]
         }),
         Link.new("writes", in_code.id, table.id),
         Link.new("represents", bean.id, pets.id, %{"runs" => [code.key]}),
         Link.new("represents", other.id, code.id),
         Aspect.intercepts(log.id, in_code.id, phase: "before", mechanism: "weaving"),
         Aspect.intercepts(log.id, in_daily.id, phase: "before", mechanism: "weaving"),
         Aspect.intercepts(log.id, save.id, phase: "before", mechanism: "weaving")
       ]
     }}
  end

  defp plain(method), do: %{"kind" => "call", "method" => method.key}

  # The nodes in a row; without the last `left` edge if the flow ends there.
  defp flow(calls, left \\ 1) do
    nodes =
      ([%{"kind" => "initial"}] ++
         calls ++ [%{"kind" => "return"} |> List.duplicate(left), %{"kind" => "final"}])
      |> List.flatten()

    %{
      "control_flow" => %{
        "nodes" => nodes,
        "edges" => for(i <- 0..(length(nodes) - 2), do: %{"from" => i, "to" => i + 1}),
        "regions" => [],
        "truncated" => false
      }
    }
  end

  defp method(class, name, attributes) do
    Element.new("function", "app", "#{class.key}##{name}()",
      name: name <> "()",
      parent: class.id,
      attributes: Map.merge(%{"kind" => "method", "access" => ["public"]}, attributes)
    )
  end
end

defmodule SdmapCliFramesTest do
  use ExUnit.Case, async: true

  alias SdmapCli.Diagram

  @plugins [SdmapCliFramesTest.Connector, SdmapCliFramesTest.Analyzer, SdmapJson, SdmapWebmap]

  setup %{tmp_dir: dir} do
    path = Path.join(dir, "sdmap.json")

    File.write!(
      path,
      JSON.encode!(%{
        "config_version" => "0.1.0",
        "name" => "Shop",
        "snapshot" => "snapshot",
        "sources" => [%{"id" => "app", "type" => "frames", "mode" => "refreshed"}],
        "outputs" => for(t <- ["json", "webmap"], do: %{"type" => t, "path" => t})
      })
    )

    {:ok, _} = SdmapCore.acquire(path, @plugins)
    project = &SdmapCli.View.project_with_shadows/3
    {:ok, %{diagnostics: []}} = SdmapCore.build(path, @plugins, project: project)
    %{path: path}
  end

  # The lines of the sequence of a method, the same with and without the index.
  defp sequence(path, method) do
    opts = [config: path, view: "code"]
    {0, served, _} = Diagram.run("sequence", method, opts, @plugins)
    {0, direct, _} = Diagram.execute("sequence", method, opts, Diagram.direct(@plugins, opts))
    served = IO.iodata_to_binary(served)
    assert served == IO.iodata_to_binary(direct)
    served |> String.split("\n", trim: true) |> Enum.map(&String.trim/1)
  end

  @tag :tmp_dir
  test "each method that a dispatched call may run has what intercepts it, with and without the index",
       %{path: path} do
    lines = sequence(path, "p.Shop#run()")
    at = &Enum.find_index(lines, fn line -> line =~ &1 end)
    assert Enum.count(lines, &(&1 =~ "«aspect» log")) == 2
    assert [_] = for(l <- lines, l =~ ~r/^(alt|else) .*Fixed$/, do: l)
    assert at.("«aspect» log") > at.(~r/^(alt|else) .*Daily$/)
    assert at.("no implementation in the map") > at.("alt Store.save()")
  end

  @tag :tmp_dir
  test "a call on a bean reaches the code that the bean runs besides, in every output",
       %{path: path, tmp_dir: dir} do
    lines = sequence(path, "p.Shop#adopt()")
    assert Enum.any?(lines, &(&1 =~ "as PetsCode"))
    assert Enum.count(lines, &(&1 =~ "«aspect» log")) == 1

    {:ok, query} =
      SdmapCli.Query.check([config: path, view: "code"], ["impact", "p.Shop#adopt()"])

    {0, impact, _} = SdmapCli.Query.execute(query, SdmapCli.Query.direct(@plugins))
    assert IO.iodata_to_binary(impact) =~ ~r/^- write «sql» pets$/m

    # The activity of the web map has the step, too.
    activities = Path.wildcard(Path.join(dir, "webmap/uml/c/*.js"))
    assert Enum.any?(activities, &(File.read!(&1) =~ "PetsCode.find()"))
  end

  @tag :tmp_dir
  test "what comes after a call that an aspect may end is possible or gone, in every output",
       %{path: path, tmp_dir: dir} do
    refute Enum.any?(sequence(path, "p.Shop#close()"), &(&1 =~ "leave"))
    assert Enum.any?(sequence(path, "p.Shop#check()"), &(&1 =~ "leave#40;#41; #40;possible#41;"))

    ask = fn command, method ->
      {:ok, query} = SdmapCli.Query.check([config: path, view: "code"], [command, method])
      {0, answer, _} = SdmapCli.Query.execute(query, SdmapCli.Query.direct(@plugins))
      IO.iodata_to_binary(answer)
    end

    refute ask.("impact", "p.Shop#close()") =~ "pets"
    assert ask.("impact", "p.Shop#check()") =~ "pets"
    assert ask.("links", "p.Shop#check()") =~ ~r/calls .*leave.*  \(possible\)$/m

    map = dir |> Path.join("json/map.json") |> File.read!() |> JSON.decode!()

    assert [%{"type" => "calls"}] =
             for(%{"attributes" => %{"runs" => "possible"}} = l <- map["links"], do: l)

    activities = Path.wildcard(Path.join(dir, "webmap/uml/c/*.js"))
    assert Enum.any?(activities, &(File.read!(&1) =~ "(possible)"))
  end

  @tag :tmp_dir
  test "code whose order nothing tells says so in every output", %{path: path, tmp_dir: dir} do
    unknown = "order not known among 2"

    ask = fn arguments ->
      {:ok, query} = SdmapCli.Query.check([config: path, view: "code"], arguments)
      {0, answer, _} = SdmapCli.Query.execute(query, SdmapCli.Query.direct(@plugins))
      IO.iodata_to_binary(answer)
    end

    count = fn text -> text |> String.split(unknown) |> length() |> Kernel.-(1) end

    assert Enum.count(sequence(path, "p.Shop#open()"), &(&1 =~ unknown)) == 1
    assert count.(ask.(["aspects", "p.Vault#turn()"])) == 2
    assert count.(ask.(["chain", "p.Shop#open()"])) == 2
    assert ask.(["path", "p.Shop#open()", "dataset:sql pets"]) =~ "(#{unknown})"

    activities = Path.wildcard(Path.join(dir, "webmap/uml/c/*.js"))
    assert Enum.any?(activities, &(File.read!(&1) =~ unknown))
  end
end
