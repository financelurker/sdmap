# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCliDispatchTest do
  use ExUnit.Case, async: false

  import ExUnit.CaptureIO

  alias SdmapCore.{Query, QueryStore}
  alias SdmapReach.Dispatch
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
    assert indexed(["build", "--no-cache", "--config", all]) == 1
    File.rm_rf!(Path.join(Path.dirname(path), "webmap"))
    assert indexed(["build", "--config", all]) == 0
  end

  # How often the command finds the targets of the calls of a map.
  defp indexed(args) do
    find = {Dispatch, :index, 3}
    Code.ensure_loaded!(Dispatch)
    :erlang.trace_pattern(find, true, [:call_count])

    try do
      capture_io(:stderr, fn -> capture_io(fn -> 0 = SdmapCli.run(args) end) end)
      {:call_count, n} = :erlang.trace_info(find, :call_count)
      n
    after
      :erlang.trace_pattern(find, false, [:call_count])
    end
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
