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

  for app <- ~w(effects-app messaging-app events-app) do
    @tag :tmp_dir
    test "what each method of #{app} uses is a step of its sequence and its activity, in order",
         %{tmp_dir: dir} do
      jar = "../../plugins/jar/test/fixtures/#{unquote(app)}/#{unquote(app)}.jar"
      File.cp!(Path.expand(jar, __DIR__), Path.join(dir, "app.jar"))
      {elements, links} = map(dir)
      by_id = Map.new(elements, &{&1.id, &1})
      {shown, activities} = drawings(elements, links)
      numbers = Map.new(shown, fn {n, e} -> {e["key"], n} end)

      compared =
        for {from, links} <- Enum.group_by(links, & &1.from),
            method = by_id[from],
            n = numbers[method.key],
            activity = activities[n],
            flow = SdmapReach.Flow.read(method.attributes["control_flow"]),
            dead = SdmapSdk.ControlFlow.unreached(method.attributes["control_flow"]),
            used = used(links, flow, method, dead, by_id),
            used != [] do
          names = Enum.uniq(used)

          assert {method.key, shown[n]["calls"] |> steps(names) |> Enum.dedup()} ==
                   {method.key, Enum.dedup(used)}

          # An activity has its steps as a graph.
          there = Enum.map(effects(activity["nodes"]), &elem(&1, 1))
          assert {method.key, names -- there} == {method.key, []}
          n
        end

      assert length(compared) > 4
    end
  end

  # The names of what a method uses, in the order of its code; what the framework sends
  # once the method is over comes last.
  defp used(links, flow, method, dead, by_id) do
    for l <- links,
        l.type in ~w(reads writes requests publishes),
        {nodes, condition} = SdmapReach.Flow.use(flow, l, method),
        condition != nil or nodes != [],
        at <- if(nodes == [], do: [:end], else: Enum.reject(nodes, &(&1 in dead))) do
      {at, by_id[l.to].name}
    end
    |> Enum.sort()
    |> Enum.map(&elem(&1, 1))
  end

  # Those of `names` that the steps of a sequence use, in its order.
  # A lambda has its steps there too.
  defp steps(["access", _text, effects | _], names),
    do: for({_dir, name, _happens} <- effects(effects), name in names, do: name)

  defp steps(["request", text | _], names),
    do: Enum.filter(names, &String.contains?(text, &1 |> String.split(".") |> List.last()))

  defp steps(list, names) when is_list(list), do: Enum.flat_map(list, &steps(&1, names))
  defp steps(_other, _names), do: []

  test "every output leaves what a generic service does to the caller that has chosen the repository" do
    {elements, links} = generic()
    by_id = Map.new(elements, &{&1.id, &1})
    targets = SdmapReach.CallTargets.find(elements, links)
    index = Query.Index.new(elements, Query.Dispatched.mark(links, targets))
    facts = SdmapUml.Effects.facts(elements, links, by_id, targets)
    own = for {method, link} <- facts.leaving, do: {method, {link.type, link.to}, link}
    [shared] = SdmapUml.Effects.reached(facts, links, by_id, [SdmapReach.Effects.numbered(own)])
    chains = SdmapWebmap.Lineage.flows(elements, links, targets)

    for name <- ["Orders", "Tags"] do
      id = fn type, key -> Enum.find(elements, &(&1.type == type and &1.key == key)).id end
      {go, table} = {id.("function", "x.#{name}Api#go()V"), id.("dataset", name)}
      {_, all, _} = shared.by_method[go]
      places = SdmapReach.Places.to_list(all)
      assert Enum.map(places, &elem(shared.all, &1)) == [{"writes", table}]
      assert asked(index, go) == [{"out", name, :always}]

      get = id.("operation", "GET /#{name}")
      assert for(i <- chains[table].produced, uniq: true, do: i.entry) -- [nil] == [get]
      {:ok, %{upstream: %{items: items}}} = Query.impact(index, [], table, [])
      assert for(i <- items, do: i.entry.id) == [get]
    end
  end

  # The controllers of two resources call Base.save(), which saves with any repository;
  # the map knows from their types what each writes.
  defp generic do
    unit = &Element.new("unit", "s", &1, name: &1, attributes: &2)
    flow = &%{"control_flow" => %{"nodes" => [%{"kind" => "initial"} | &1], "edges" => &2}}
    call = &%{"kind" => "call", "method" => &1.key, "dispatch" => &2}
    given = %{"inherited" => ["x.Repo"]}

    method = fn unit, name, attributes ->
      Element.new("function", "s", "#{unit.key}##{name}()V",
        name: name,
        parent: unit.id,
        attributes: attributes
      )
    end

    [repo, base] = [unit.("x.Repo", %{"kind" => "interface"}), unit.("x.Base", %{})]
    save = method.(repo, "save", given)
    all = method.(base, "save", flow.([call.(save, true)], [%{"from" => 0, "to" => 1}]))

    parts =
      for name <- ["Orders", "Tags"] do
        orders = unit.("x.#{name}", %{"kind" => "interface", "interfaces" => ["x.Repo"]})
        api = unit.("x.#{name}Api", %{})
        bean = Element.new("component", "s", orders.key, name: orders.key)
        own = method.(orders, "save", given)
        go = method.(api, "go", flow.([call.(all, false)], [%{"from" => 0, "to" => 1}]))
        get = Element.new("operation", "s", "GET /#{name}", name: name)
        table = Element.new("dataset", "s", name, name: name)

        {[orders, api, bean, own, go, get, table],
         [
           Link.new("represents", bean.id, orders.id),
           Link.new("implements", own.id, save.id),
           Link.new("writes", own.id, table.id),
           Link.new("calls", go.id, all.id),
           Link.new("writes", go.id, table.id),
           Link.new("exposes", go.id, get.id)
         ]}
      end

    {elements, links} = Enum.unzip(parts)
    links = [Link.new("calls", all.id, save.id, %{"dispatch" => true}) | Enum.concat(links)]
    elements = Enum.sort_by([repo, base, save, all | Enum.concat(elements)], & &1.id)
    {elements, Enum.sort_by(links, &Link.sort_key/1)}
  end

  # The effects that the drawings of each method show, by its key.
  defp drawn(elements, links) do
    {shown, activities} = drawings(elements, links)

    for {n, %{"key" => key} = e} <- shown, a = activities[n], into: %{} do
      {key, [effects([e["effects"], e["aspects"]]), effects([a["nodes"], a["effects"]])]}
    end
  end

  # What the web map writes of each method and its activity, by its number.
  defp drawings(elements, links) do
    app = %SdmapSdk.Output.Input{name: "App", elements: elements, links: links, sources: []}
    {:ok, files} = SdmapWebmap.render(app, %{})

    json =
      for {"uml/" <> <<dir::binary-size(1)>> <> "/" <> _, content} <- files, dir in ["d", "f"] do
        [_, json] = Regex.run(~r/\A[^(]*\((.*)\);?\s*\z/s, IO.iodata_to_binary(content))
        [_, data | more] = JSON.decode!("[" <> json <> "]")

        {dir,
         if(dir == "f", do: with_lists(data, List.to_tuple(Enum.at(more, 1) || [])), else: data)}
      end

    shown = for {"d", %{"elements" => all}} <- json, {n, e} <- all, into: %{}, do: {n, e}

    {shown, for({"f", all} <- json, {n, a} <- all, into: %{}, do: {n, a})}
  end

  # A file has each list of effects once, at the place that `s` says.
  defp with_lists(%{"s" => at} = list, lists) when map_size(list) == 1,
    do: lists |> elem(at) |> with_lists(lists)

  defp with_lists(%{} = all, lists), do: Map.new(all, fn {k, v} -> {k, with_lists(v, lists)} end)
  defp with_lists(all, lists) when is_list(all), do: Enum.map(all, &with_lists(&1, lists))
  defp with_lists(other, _lists), do: other

  # The effects anywhere in a drawing: `[name, technology, shape, direction, deep, …]`.
  # What the map does not know (`gap`) is none.
  defp effects([name, _tech, shape, dir, deep | _])
       when is_binary(name) and is_binary(shape) and dir in ["in", "out"] and is_integer(deep),
       do: if(shape in ["message", "gap"], do: [], else: [{dir, name, happens(deep)}])

  defp effects(list) when is_list(list), do: Enum.flat_map(list, &effects/1)
  defp effects(_other), do: []

  # 8 more: it goes on behind the contract.
  defp happens(deep) when deep >= 8, do: happens(deep - 8)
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
