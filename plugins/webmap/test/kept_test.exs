# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

defmodule SdmapWebmap.Activity.KeptTest do
  use ExUnit.Case, async: false
  use ExUnitProperties

  alias SdmapSdk.{Element, Link}
  alias SdmapTest.CallCount
  alias SdmapWebmap.Activity.{Kept, Known, Shared}
  alias SdmapWebmap.Goldens

  @maps (for {app, plugins} <- [
               {"shop-app", ~w(jar jpa flyway spring)},
               {"web-aspects-app", ~w(jar spring)},
               {"messaging-app", ~w(jar spring)},
               {"events-app", ~w(jar spring)},
               {"pipeline-app", ~w(jar spring reactor)}
             ] do
           Goldens.map(
             for p <- plugins,
                 file = Path.expand("../../#{p}/test/golden/#{app}.jsonl", __DIR__),
                 File.exists?(file),
                 do: file
           )
         end)

  defp input({elements, links}) do
    %SdmapSdk.Output.Input{
      name: "Demo",
      sources: [%{id: "s", type: "jar", mode: :pinned, snapshot: String.duplicate("a", 64)}],
      elements: Enum.sort_by(elements, & &1.id),
      links: links |> Enum.sort_by(&Link.sort_key/1) |> Enum.uniq()
    }
  end

  defp rendered(map, state) do
    {:ok, files, state} = map |> input() |> SdmapWebmap.render_after(%{}, state)
    {contents(files), state}
  end

  defp whole(map) do
    {:ok, files} = map |> input() |> SdmapWebmap.render(%{})
    contents(files)
  end

  defp contents(files), do: Map.new(files, fn {path, c} -> {path, IO.iodata_to_binary(c)} end)

  # A change of a map: `at` chooses what it is about. Changes may leave nothing.
  defp change({[], _} = map, _change), do: map

  defp change({elements, links}, {:remove, at}) do
    id = Enum.at(elements, rem(at, length(elements))).id
    gone = below([id], Enum.group_by(elements, & &1.parent, & &1.id), MapSet.new())

    {Enum.reject(elements, &(&1.id in gone)),
     Enum.reject(links, &(&1.from in gone or &1.to in gone))}
  end

  defp change({elements, links}, {:unlink, at}),
    do: {elements, List.delete_at(links, rem(at, max(length(links), 1)))}

  defp change({elements, links}, {:rename, at}) do
    {List.update_at(elements, rem(at, length(elements)), &%{&1 | name: &1.name <> "X"}), links}
  end

  defp change({elements, links}, {:move, at}) do
    # The code of a method is one line further down.
    methods = Enum.filter(elements, &match?(%{attributes: %{"control_flow" => %{}}}, &1))

    case Enum.at(methods, rem(at, max(length(methods), 1))) do
      nil ->
        {elements, links}

      %{id: id} ->
        {Enum.map(elements, &if(&1.id == id, do: moved(&1), else: &1)), links}
    end
  end

  defp change({elements, links}, {:retype, at}) do
    classes = Enum.filter(elements, &match?(%{attributes: %{"fields" => [_ | _]}}, &1))
    id = Enum.at(classes, rem(at, max(length(classes), 1)), %{id: nil}).id

    {Enum.map(elements, fn
       %{id: ^id} = e ->
         update_in(
           e.attributes["fields"],
           &Enum.map(&1, fn f -> Map.put(f, "type", "x.Other") end)
         )

       e ->
         e
     end), links}
  end

  defp change({elements, links}, {:qualify, at, attributes}) do
    {calls, others} = Enum.split_with(links, &(&1.type in ~w(calls publishes requests)))

    calls =
      List.update_at(calls, rem(at, max(length(calls), 1)), fn l ->
        Link.new(l.type, l.from, l.to, Map.merge(l.attributes, attributes))
      end)

    {elements, calls ++ others}
  end

  defp change({elements, links}, {:link, type, from, to}) do
    [from, to] = for at <- [from, to], do: Enum.at(elements, rem(at, length(elements))).id
    {elements, [Link.new(type, from, to) | links]}
  end

  defp moved(%Element{} = e) do
    update_in(e.attributes["control_flow"]["nodes"], fn nodes ->
      Enum.map(nodes, fn
        %{"line" => line} = n when is_integer(line) -> %{n | "line" => line + 1}
        n -> n
      end)
    end)
  end

  defp below([], _children, seen), do: seen

  defp below(ids, children, seen) do
    ids |> Enum.flat_map(&Map.get(children, &1, [])) |> below(children, Enum.into(ids, seen))
  end

  defp changes do
    at = integer(0..100_000)

    one_of([
      {constant(:remove), at},
      {constant(:unlink), at},
      {constant(:rename), at},
      {constant(:move), at},
      {constant(:retype), at},
      {constant(:qualify), at,
       member_of([%{"runs" => "possible"}, %{"handed" => true}, %{"dispatch" => true}])},
      {constant(:link), member_of(~w(calls reads writes publishes)), at, at}
    ])
  end

  property "what is taken again is what would be made, whatever changed since" do
    check all(
            map <- member_of(@maps),
            steps <- list_of(list_of(changes(), min_length: 1, max_length: 3), length: 1..3),
            max_runs: 25
          ) do
      # From each state to the next, and at last back to the map.
      {_map, state} =
        Enum.reduce(steps, {map, map |> rendered(nil) |> elem(1)}, fn changes, {map, state} ->
          map = Enum.reduce(changes, map, &change(&2, &1))
          {files, state} = rendered(map, state)
          assert files == whole(map)
          {map, state}
        end)

      assert map |> rendered(state) |> elem(0) == whole(map)
    end
  end

  # A class for each of `n` methods, each with a call of the one after it.
  defp chain(n) do
    pkg = Element.new("namespace", "s", "p", layers: ["java"])

    classes =
      for i <- 1..n,
          do: Element.new("unit", "s", "p.C#{i}", name: "C#{i}", parent: pkg.id, layers: ["java"])

    methods =
      for {class, i} <- Enum.with_index(classes, 1) do
        nodes = [%{"kind" => "initial"}, %{"kind" => "call", "method" => "p.C#{i + 1}#run()V"}]
        flow = %{"nodes" => nodes, "edges" => [%{"from" => 0, "to" => 1}]}

        Element.new("function", "s", "#{class.key}#run()V",
          name: "run()",
          parent: class.id,
          layers: ["java"],
          attributes: %{"control_flow" => flow}
        )
      end

    calls =
      for [a, b] <- Enum.chunk_every(methods, 2, 1, :discard), do: Link.new("calls", a.id, b.id)

    {[pkg | classes] ++ methods, calls}
  end

  test "after a change, only what it affects is made, and asking grows with the map" do
    count = fn n ->
      {elements, links} = map = chain(n)
      {_files, state} = rendered(map, nil)

      changed =
        Enum.map(elements, fn
          %{key: "p.C20#run()V"} = e -> %{e | name: "runs()"}
          e -> e
        end)

      {_, made} =
        CallCount.by_function([Shared, Known, Kept], fn -> rendered({changed, links}, state) end)

      # The method itself and the one that calls it.
      assert made[{Shared, :written, 2}] == 2
      made |> Map.values() |> Enum.sum()
    end

    [once, twice] = for n <- [100, 200], do: count.(n)
    assert twice / once < 2.2
  end

  test "a diagram whose boxes and lines are the same is not arranged again" do
    [{elements, links} | _] = @maps
    {files, state} = rendered({elements, links}, nil)

    {{same, state}, counts} =
      CallCount.by_function([SdmapUml.Layout.Labels], fn -> rendered({elements, links}, state) end)

    assert same == files
    # Only the diagrams of components have lines that are placed each time.
    {_, all} =
      CallCount.by_function([SdmapUml.Layout.Labels], fn -> rendered({elements, links}, nil) end)

    place = {SdmapUml.Layout.Labels, :place, 3}
    assert counts[place] < all[place] / 2

    # A state that cannot be read, in whole or in its texts, is as none.
    unread = :erlang.term_to_binary([<<131>>, <<131>>])

    for broken <- ["", "no state", unread],
        do: assert({^files, _} = rendered({elements, links}, broken))

    assert {^files, _} = rendered({elements, links}, state)
  end

  test "a state from before the effects had other places is still used" do
    [map | _] = @maps
    {_, state} = rendered(map, nil)
    # A table that sorts before all others moves the place of each effect.
    {elements, links} = map
    code = Enum.find(elements, &match?(%{attributes: %{"control_flow" => %{}}}, &1))

    table =
      Element.new("dataset", "s", "0",
        name: "0",
        attributes: %{"contract" => %{"technology" => "sql"}}
      )

    more = {[table | elements], [Link.new("writes", code.id, table.id) | links]}
    {{files, _}, some} = CallCount.by_function([Shared], fn -> rendered(more, state) end)
    {_, all} = CallCount.by_function([Shared], fn -> rendered(more, nil) end)
    assert files == whole(more)
    assert some[{Shared, :written, 2}] < all[{Shared, :written, 2}] / 2
  end
end
