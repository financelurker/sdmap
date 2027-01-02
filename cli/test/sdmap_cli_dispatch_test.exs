# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../spec/test/support/call_count.ex", __DIR__)

defmodule SdmapCliDispatchTest do
  use ExUnit.Case, async: false

  import ExUnit.CaptureIO

  alias SdmapCore.{Query, QueryStore}
  alias SdmapCore.Query.Dispatched
  alias SdmapReach.{CallTargets, Dispatch}
  alias SdmapSdk.Element

  # The injection app: a bean that gets others injected in each way Spring
  # knows and calls them. The query index that a build writes follows each
  # dispatched call to the methods that the web map's activities draw as
  # its branches (`SdmapReach.Dispatch.targets/5`), so that the query and
  # the web map name the same targets.
  @fixture Path.expand("../../plugins/jar/test/fixtures/injection-app/injection-app.jar", __DIR__)

  setup_all do
    dir = Path.join(System.tmp_dir!(), "sdmap-dispatch-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    File.cp!(@fixture, Path.join(dir, "app.jar"))

    config = %{
      "config_version" => "0.1.0",
      "name" => "Injection app",
      "snapshot" => "sdmap/snapshot",
      "sources" => [
        %{
          "id" => "app",
          "type" => "jar",
          "mode" => "refreshed",
          "options" => %{"path" => "app.jar"}
        }
      ],
      "analyzers" => [%{"type" => "jar"}, %{"type" => "spring"}],
      "outputs" => [%{"type" => "json", "path" => "sdmap/json"}]
    }

    path = Path.join(dir, "sdmap.json")
    File.write!(path, JSON.encode!(config))

    capture_io(:stderr, fn ->
      capture_io(fn ->
        0 = SdmapCli.run(["acquire", "--config", path])
        0 = SdmapCli.run(["build", "--config", path])
      end)
    end)

    on_exit(fn -> File.rm_rf!(dir) end)
    %{config: path}
  end

  defp code?(%Element{attributes: attributes}), do: is_map(attributes["control_flow"])

  # Each dispatched call of a method in the map: the calling and the
  # called method, and for each place that makes the call the methods
  # that the activity draws there.
  defp dispatched(elements, links) do
    index = Dispatch.index(elements, links, Dispatch.implementations(elements, links))
    by_key = for %Element{type: "function"} = e <- elements, into: %{}, do: {e.key, e}

    for %Element{type: "function", attributes: %{"control_flow" => %{"nodes" => nodes}}} =
          caller <- elements,
        %{"kind" => "call", "dispatch" => true, "method" => key} = node <- nodes,
        target = by_key[key],
        target != nil do
      drawn = for {_class, m} <- Dispatch.targets(index, target, node, caller), do: m.key
      {{caller, target}, drawn}
    end
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  test "a build finds what the calls run once, for all outputs and the query index", %{
    config: path
  } do
    outputs = for type <- ["json", "mermaid", "webmap"], do: %{"type" => type, "path" => type}
    config = path |> File.read!() |> JSON.decode!() |> Map.put("outputs", outputs)
    all = Path.join(Path.dirname(path), "all.json")
    File.write!(all, JSON.encode!(config))

    # A build that analyzes, then one that has the map from the cache.
    File.rm_rf!(Path.join(Path.dirname(path), "sdmap/cache"))
    assert indexed(["build", "--config", all]) == 1
    File.rm_rf!(Path.join(Path.dirname(path), "webmap"))
    assert indexed(["build", "--config", all]) == 0
  end

  # How often the command finds the targets of the calls of a map.
  defp indexed(args) do
    run = fn -> capture_io(fn -> 0 = SdmapCli.run(args) end) end

    {_, counts} =
      SdmapTest.CallCount.by_function(Dispatch, fn -> capture_io(:stderr, run) end)

    Enum.sum_by([index: 3, index_of: 4], fn {f, a} -> Map.get(counts, {Dispatch, f, a}, 0) end)
  end

  test "the diagram without the query index knows what the calls reach", %{config: config} do
    plugins = SdmapCli.plugins()
    {:ok, _config, built} = SdmapCore.build_map(config, plugins, cache: :only)
    {:ok, source} = SdmapCli.Diagram.direct(plugins, config: config).()
    {:ok, abstract} = source.abstract.("augmented")

    {_links, reached} = Dispatched.split(abstract.links)
    assert map_size(reached) > 0
    assert reached == Map.take(CallTargets.reached(built.call_targets), Map.keys(reached))
  end

  test "the diagrams, the web map and the query name the same classes a method calls", %{
    config: path
  } do
    outputs = for type <- ["mermaid", "webmap"], do: %{"type" => type, "path" => type}
    config = path |> File.read!() |> JSON.decode!() |> Map.put("outputs", outputs)
    drawn = Path.join(Path.dirname(path), "drawn.json")
    File.write!(drawn, JSON.encode!(config))
    output(["build", "--config", drawn])

    entry = "Client.run(String, Notifier)"
    code = ["--view", "code", "--config", drawn]
    diagram = output(["diagram", "sequence", entry | code])

    # Read from the query index, and from the map without it.
    opts = [view: "code", config: drawn]
    source = SdmapCli.Diagram.direct(SdmapCli.plugins(), opts)
    {0, direct, _} = SdmapCli.Diagram.execute("sequence", entry, opts, source)
    assert IO.iodata_to_binary(direct) == diagram

    mermaid = Path.wildcard(Path.join(Path.dirname(path), "mermaid/diagrams/*.mmd"))
    assert Enum.any?(mermaid, &(File.read!(&1) == diagram))

    {:ok, read, built} = SdmapCore.build_map(drawn, SdmapCli.plugins(), cache: :only)
    by_id = Map.new(built.elements, &{&1.id, &1})
    run = Enum.find(built.elements, &(&1.name == "run(String, Notifier)"))
    implementations = Dispatch.implementations(built.elements, built.links)

    # The classes with a method that one of the calls of `run` could run.
    possible =
      for {{%{id: id}, target}, _places} <- dispatched(built.elements, built.links),
          id == run.id,
          m <- Map.get(implementations, target.id, []),
          "synthetic" not in Map.get(m.attributes, "access", []),
          uniq: true,
          do: m

    all = MapSet.new(possible, &by_id[&1.parent].name)

    named = fn names -> names |> MapSet.new() |> MapSet.intersection(all) end

    in_diagram = fn text ->
      named.(for [_, name] <- Regex.scan(~r/participant p\d+ as (\w+)$/m, text), do: name)
    end

    {:ok, store} = QueryStore.open(read, SdmapCore.Plugins.new(SdmapCli.plugins()))

    {:ok, _run, chain} =
      QueryStore.with_store(store, &Query.chain(&1.index, [], run.id, depth: 1, limit: 1000))

    called = MapSet.new(chain.items, & &1.element.id)
    in_chain = named.(for m <- possible, m.id in called, do: by_id[m.parent].name)
    assert MapSet.size(in_chain) < MapSet.size(all)
    assert in_diagram.(diagram) == in_chain
    assert named.(web_map_classes(Path.join(Path.dirname(path), "webmap"), run.name)) == in_chain

    # The impact of a method goes on through its callers, as a deeper diagram.
    in_impact =
      for m <- possible,
          output(["query", "impact", m.id | code]) =~ entry,
          do: by_id[m.parent].name

    deeper = output(["diagram", "sequence", entry, "--depth", "5" | code])
    assert in_diagram.(deeper) == named.(in_impact)
  end

  defp output(args) do
    {out, _err} =
      with_io(:stderr, fn -> capture_io(fn -> assert SdmapCli.run(args) == 0 end) end)

    out
  end

  # The names of the classes that the web map's sequence of a method sends
  # messages to: a call is [method, class, …], or ["alt", name, calls, labels].
  defp web_map_classes(dir, method) do
    args =
      for file <- Path.wildcard(Path.join(dir, "uml/**/*.js")),
          [_, json] = Regex.run(~r/\ASDMAP_UML\.\w+\((.*)\);\n\z/s, File.read!(file)),
          arg <- JSON.decode!("[" <> json <> "]"),
          is_map(arg),
          do: arg

    elements = for %{"elements" => %{} = all} <- args, {n, e} <- all, into: %{}, do: {n, e}
    names = for %{"names" => %{} = all} <- args, {n, name} <- all, into: %{}, do: {n, name}
    names = Map.merge(names, Map.new(elements, fn {n, e} -> {n, e["name"]} end))
    [calls] = for {_, %{"name" => ^method, "calls" => calls}} <- elements, do: calls

    calls
    |> Enum.flat_map(fn
      ["alt", _name, targets, _labels] -> targets
      call -> [call]
    end)
    |> Enum.flat_map(fn
      [_method, class | _] when is_integer(class) -> [names["#{class}"]]
      _ -> []
    end)
  end

  test "a query answers the same with and without the query index", %{config: path} do
    plugins = SdmapCli.plugins()
    {:ok, config, built} = SdmapCore.build_map(path, plugins, cache: :only)
    {:ok, store} = QueryStore.open(config, SdmapCore.Plugins.new(plugins))
    # The entry that runs Client.run(), which makes the dispatched calls.
    run = Enum.find(built.elements, &(&1.name == "Client.run(String, Notifier)")).id

    queries =
      for view <- ["augmented", "code"],
          {args, more} <- [
            {["chain", run], [depth: 3]},
            {["links", run], [depth: 2]},
            {["impact", run], []}
          ] do
        opts = [config: path, format: "json", view: view, limit: 1000] ++ more
        {:ok, query} = SdmapCli.Query.check(opts, args)
        query
      end

    QueryStore.with_store(store, fn store ->
      for query <- queries do
        assert {0, answer, _} = SdmapCli.Query.execute(query, SdmapCli.Query.stored(store))
        assert {0, ^answer, _} = SdmapCli.Query.execute(query, SdmapCli.Query.direct(plugins))
        refute IO.iodata_to_binary(answer) =~ "sdmap.reaches"
      end
    end)
  end

  test "the query follows a dispatched call to the methods its activity draws", %{config: path} do
    plugins = SdmapCli.plugins()
    {:ok, config, built} = SdmapCore.build_map(path, plugins, cache: :only)
    {:ok, store} = QueryStore.open(config, SdmapCore.Plugins.new(plugins))
    calls = dispatched(built.elements, built.links)
    overriding = Dispatch.implementations(built.elements, built.links)

    checked =
      QueryStore.with_store(store, fn store ->
        for {{caller, target}, places} <- calls, Enum.all?(places, &(&1 != [])) do
          {:ok, _, page} = Query.chain(store.index, [], caller.id, depth: 1, limit: 1000)

          followed =
            for %{link: %{type: "calls", to: to}, element: e} <- page.items,
                to == target.id and code?(e),
                do: e.key

          drawn = places |> Enum.concat() |> Enum.uniq() |> Enum.sort()
          assert Enum.sort(followed) == drawn

          all = for m <- Map.get(overriding, target.id, []), uniq: true, do: m.key
          {caller.name, target.name, length(drawn), length(all)}
        end
      end)

    # The fixture narrows: some calls reach fewer methods than implement
    # the called one, and a call on any object reaches them all.
    assert Enum.any?(checked, fn {_, _, drawn, all} -> drawn < all end)
    assert Enum.any?(checked, fn {_, _, drawn, all} -> drawn == all and all > 1 end)

    # A call of a generic interface goes through the bridge to the method
    # of the one bean with these type arguments.
    assert {"run(String, Notifier)", "handle(Object)", 1, _several} =
             Enum.find(checked, &(elem(&1, 1) == "handle(Object)"))
  end
end
