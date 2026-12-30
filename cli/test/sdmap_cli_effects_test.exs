# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCliEffectsTest do
  # Not async: a build here prints to standard error, which `capture_io(:stderr)`
  # captures for every process at once, so another test that captures it at the
  # same time (such as SdmapCliHelpTest) would get these lines too.
  use ExUnit.Case, async: false

  import ExUnit.CaptureIO

  alias SdmapCore.Query
  alias SdmapSdk.{Element, Link}

  # What a method causes reads the same everywhere: `query impact` and the component
  # diagram name the same contracts and say of the same ones that they are only possible,
  # or happen on some ways through the code only.
  # The activity and the sequence diagram show nothing else: they leave out what
  # a step has more than a few of, and what framework code causes that stands there as a
  # text. What a branch of their own shows is no condition of what stands in it.
  # What stands in a branch for one class of object says by the branch that it is.
  @branches %{"effects-app" => ["export_tax", "home_tax"]}

  @apps %{
    "order-service" => "../../examples/order-service/order-app.jar",
    "aop-app" => "../../plugins/jar/test/fixtures/aop-app/aop-app.jar",
    "callbacks-app" => "../../plugins/jar/test/fixtures/callbacks-app/callbacks-app.jar",
    "effects-app" => "../../plugins/jar/test/fixtures/effects-app/effects-app.jar"
  }

  for {app, jar} <- @apps do
    @tag :tmp_dir
    test "every output shows the same effects of a method of #{app}", %{tmp_dir: dir} do
      File.cp!(Path.expand(unquote(jar), __DIR__), Path.join(dir, "app.jar"))
      {elements, links} = map(dir)
      by_id = Map.new(elements, &{&1.id, &1})
      drawn = drawn(elements, links)
      targets = SdmapReach.CallTargets.find(elements, links)
      roots = SdmapUml.Build.build(elements, links, {elements, links, targets})

      index = Query.Index.new(elements, Query.Dispatched.mark(links, targets))

      compared =
        for %{element: id, uses: uses} <- Enum.flat_map(roots, &behaviours/1),
            Map.has_key?(drawn, by_id[id].key) do
          asked = asked(index, id)
          name = &by_id[&1].name

          component =
            for u <- uses, u.side == :out, not u.back, do: {name.(u.element), u.happens}

          assert {id, once(component)} ==
                   {id, asked |> Enum.map(&Tuple.delete_at(&1, 0)) |> once()}

          own =
            for l <- links, l.from == id, SdmapReach.Effects.leaves?(l, by_id) do
              {dir(l.type), name.(l.to), SdmapReach.runs(l)}
            end

          for shown <- drawn[by_id[id].key] do
            asked = once(asked)
            shown = once(own ++ shown)
            # Nothing else, nothing as sure that is only possible, and nothing that
            # always happens as conditional.
            assert {id, Map.keys(shown) -- Map.keys(asked)} == {id, []}

            assert {id, for({e, :always} <- asked, shown[e] == :conditional, do: e)} ==
                     {id, []}

            sure =
              for {{_dir, name} = e, happens} when happens != :possible <- shown,
                  asked[e] == :possible,
                  do: name

            assert {id, sure -- Map.get(@branches, unquote(app), [])} == {id, []}
            {id, map_size(shown), map_size(asked)}
          end
        end

      assert length(compared) > 2
    end
  end

  # The effects that the drawings of each method show, by its key.
  defp drawn(elements, links) do
    app = %SdmapSdk.Output.Input{name: "App", elements: elements, links: links, sources: []}
    {:ok, files} = SdmapWebmap.render(app, %{})

    json =
      for {"uml/" <> <<dir::binary-size(1)>> <> "/" <> _, content} <- files, dir in ["d", "f"] do
        [_, json] = Regex.run(~r/\A[^(]*\((.*)\);?\s*\z/s, IO.iodata_to_binary(content))
        [_, data | _] = JSON.decode!("[" <> json <> "]")
        {dir, data}
      end

    shown = for {"d", %{"elements" => all}} <- json, {n, e} <- all, into: %{}, do: {n, e}

    activities =
      for {"f", all} <- json, {n, a} <- all, into: %{}, do: {n, [a["nodes"], a["effects"]]}

    for {n, %{"key" => key} = e} <- shown, nodes = activities[n], into: %{} do
      {key, [effects([e["effects"], e["aspects"]]), effects(nodes)]}
    end
  end

  # The effects anywhere in a drawing: `[name, technology, shape, direction, deep, …]`.
  # What the map does not know (`gap`) is none.
  defp effects([name, _tech, shape, dir, deep | _])
       when is_binary(name) and is_binary(shape) and dir in ["in", "out"] and is_integer(deep),
       do: if(shape in ["message", "gap"], do: [], else: [{dir, name, happens(deep)}])

  defp effects(list) when is_list(list), do: Enum.flat_map(list, &effects/1)
  defp effects(_other), do: []

  defp happens(deep) when deep in [0, 1], do: :always
  defp happens(deep) when deep in [2, 3], do: :possible
  defp happens(deep) when deep in [4, 5], do: :conditional

  defp asked(index, id) do
    {:ok, r} = Query.impact(index, [], id, [])

    for e <- r.downstream, e.through == nil do
      happens =
        cond do
          e.possible -> :possible
          e.conditional -> :conditional
          true -> :always
        end

      {dir(e.link.type), e.element.name, happens}
    end
  end

  defp dir("reads"), do: "in"
  defp dir(_type), do: "out"

  # Each once, as sure as where it is surest.
  defp once(effects) do
    effects
    |> Enum.group_by(&Tuple.delete_at(&1, tuple_size(&1) - 1), &elem(&1, tuple_size(&1) - 1))
    |> Map.new(fn {effect, several} -> {effect, SdmapReach.Effects.surest(several)} end)
  end

  defp behaviours(node), do: node.behaviours ++ Enum.flat_map(node.children, &behaviours/1)

  defp map(dir) do
    config = Path.join(dir, "sdmap.json")

    File.write!(
      config,
      JSON.encode!(%{
        "config_version" => "0.1.0",
        "name" => "App",
        "snapshot" => "snapshot",
        "sources" => [
          %{
            "id" => "app",
            "type" => "jar",
            "mode" => "refreshed",
            "options" => %{"path" => "app.jar"}
          }
        ],
        "outputs" => [%{"type" => "json", "path" => "json"}]
      })
    )

    capture_io(:stderr, fn ->
      capture_io(fn -> assert SdmapCli.run(["run", "--config", config]) == 0 end)
    end)

    map = dir |> Path.join("json/map.json") |> File.read!() |> JSON.decode!()

    elements =
      for e <- map["elements"],
          do: struct(Element, for({k, v} <- e, do: {String.to_existing_atom(k), v}))

    links =
      for l <- map["links"], do: Link.new(l["type"], l["from"], l["to"], l["attributes"] || %{})

    {elements, links}
  end
end
