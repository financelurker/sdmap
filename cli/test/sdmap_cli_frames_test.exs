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
  def provides, do: ~w(artifact unit function calls implements intercepts)
  @impl true
  def applies?(_input), do: true

  # Shop.run() calls Rate.of(), which Fixed and Daily implement, and
  # Store.save(), which nothing implements. Audit.log() intercepts
  # Daily.of() and Store.save().
  @impl true
  def analyze(_input) do
    artifact = Element.new("artifact", "app", "shop", name: "shop")

    [shop, rate, fixed, daily, store, audit] =
      classes =
      for n <- ~w(Shop Rate Fixed Daily Store Audit),
          do:
            Element.new("unit", "app", "p." <> n,
              name: n,
              parent: artifact.id,
              attributes: %{"kind" => "class"}
            )

    of = method(rate, "of", %{"access" => ["abstract"]})
    save = method(store, "save", %{"access" => ["abstract"]})
    [in_fixed, in_daily] = methods = for c <- [fixed, daily], do: method(c, "of", %{})
    log = method(audit, "log", %{})
    call = &%{"kind" => "call", "method" => &1.key, "dispatch" => true}

    run =
      method(shop, "run", %{
        "control_flow" => %{
          "nodes" => [%{"kind" => "initial"}, call.(of), call.(save), %{"kind" => "final"}],
          "edges" => for(i <- 0..2, do: %{"from" => i, "to" => i + 1}),
          "regions" => [],
          "truncated" => false
        }
      })

    {:ok,
     %Contribution{
       elements: [artifact, of, save, log, run] ++ methods ++ classes,
       links: [
         Link.new("calls", run.id, of.id, %{"order" => 0, "dispatch" => true}),
         Link.new("calls", run.id, save.id, %{"order" => 1, "dispatch" => true}),
         Link.new("implements", in_fixed.id, of.id),
         Link.new("implements", in_daily.id, of.id),
         Aspect.intercepts(log.id, in_daily.id, phase: "before", mechanism: "weaving"),
         Aspect.intercepts(log.id, save.id, phase: "before", mechanism: "weaving")
       ]
     }}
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

  @plugins [SdmapCliFramesTest.Connector, SdmapCliFramesTest.Analyzer, SdmapJson]

  @tag :tmp_dir
  test "each method that a dispatched call may run has its frames, with and without the index",
       %{tmp_dir: dir} do
    path = Path.join(dir, "sdmap.json")

    File.write!(
      path,
      JSON.encode!(%{
        "config_version" => "0.1.0",
        "name" => "Shop",
        "snapshot" => "snapshot",
        "sources" => [%{"id" => "app", "type" => "frames", "mode" => "refreshed"}],
        "outputs" => [%{"type" => "json", "path" => "json"}]
      })
    )

    {:ok, _} = SdmapCore.acquire(path, @plugins)
    project = &SdmapCli.View.project_with_shadows/3
    {:ok, %{diagnostics: []}} = SdmapCore.build(path, @plugins, project: project)

    [served, direct] =
      for more <- [[], [no_cache: true]] do
        opts = [config: path, view: "code"] ++ more
        {0, out, _} = SdmapCli.Diagram.run("sequence", "p.Shop#run()", opts, @plugins)
        IO.iodata_to_binary(out)
      end

    assert served == direct

    lines = served |> String.split("\n", trim: true) |> Enum.map(&String.trim/1)
    at = &Enum.find_index(lines, fn line -> line =~ &1 end)
    assert Enum.count(lines, &(&1 =~ "Audit.log before")) == 2
    assert [_] = for(l <- lines, l =~ ~r/^(alt|else) .*Fixed$/, do: l)
    assert at.("Audit.log before") > at.(~r/^(alt|else) .*Daily$/)
    assert at.("no implementation in the map") > at.("alt Store.save()")
  end
end
