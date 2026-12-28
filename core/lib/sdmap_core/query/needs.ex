# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCore.Query.Needs do
  @moduledoc """
  Which calls that may run one of several methods have to run which of them
  so that the code gets to a use of `SdmapCore.Query.Abstract`, in words:
  `if the call goes to OrderPort`.

  The way of a use is only the first one to its method. What others of the
  methods of a call lead to as well does not depend on the first alone, and
  what they all do, or the code besides, not on the call. So this follows all
  ways.
  """

  @max_names 4

  @typedoc """
  What one of the methods of a call depends on: the method that makes the
  call, the one that it names, and where it may go: the name of the class, the
  id of the method there, and all that the call may run.
  """
  @type only ::
          {:goes_to, String.t(), String.t(), {[String.t()], MapSet.t(), MapSet.t()}}

  @typedoc "A method by its id, and the place of the call if only this way to it counts."
  @type at :: String.t() | {term(), String.t()}

  @typedoc "A way from a method to another one, with what it depends on and its step."
  @type way :: {at(), at(), only() | nil, step :: term()}

  @typedoc """
  The `ways` that the chain has gone, whether a method that it has not gone
  through `leads?` to a use, how that one `goes_on`, and whether the step of a way
  `runs?` always.
  """
  @type graph :: %{
          ways: [way()],
          leads?: (String.t() -> boolean()),
          goes_on: (at() -> [way()]),
          runs?: (at(), step :: term() -> boolean())
        }

  @doc """
  The `uses` with every `t:only/0` in their conditions, and in those of their
  `path`, in words. `at` of a use names the method that has it, and `start` is
  the method that the ways start from. If only the way of a use says that it
  always runs, that is not known (`nil`).
  """
  @spec in_words([map()], String.t(), graph()) :: [map()]
  def in_words(uses, start, graph) do
    if Enum.any?(uses, fn use -> Enum.any?(use.path, &only?/1) end) do
      onward = graph.ways |> onward(graph, %{}) |> Map.new(&in_order/1)
      needs = needs(onward, start)
      uses = Enum.map(uses, &named(&1, at(needs, &1)))
      free? = Enum.any?(uses, &(&1.condition == []))
      always? = if free?, do: always?(onward, start, graph)

      Enum.map(
        uses,
        &if(&1.condition == [] and not always?.(&1), do: unknown(&1), else: free(&1))
      )
    else
      uses
    end
  end

  # With `[]` for what does not depend on such a call.
  defp named(use, needs) do
    # Of two calls that name one method, the last one.
    needs =
      for {_, by, to, ways} <- Enum.reverse(needs),
          key <- [{by, to}, to],
          into: %{},
          do: {key, ways}

    said = &%{&1 | condition: said(&1.condition, needs)}
    said.(%{use | path: Enum.map(use.path, said)})
  end

  defp free(use) do
    path = Enum.reject(use.path, &(&1.condition == []))
    %{use | condition: if(use.condition == [], do: :always, else: use.condition), path: path}
  end

  defp unknown(use) do
    unknown = &if(&1.condition == [], do: %{&1 | condition: nil}, else: &1)
    unknown.(%{use | path: Enum.map(use.path, unknown)})
  end

  # Whether the code always comes to a method, whatever the calls run.
  defp always?(onward, start, graph) do
    runs? = fn {from, ways} -> {from, Enum.filter(ways, &graph.runs?.(from, elem(&1, 2)))} end
    needs = onward |> Map.new(runs?) |> needs(start)
    &(not (&1 |> then(fn use -> at(needs, use) end) |> Enum.any?(fn call -> open?(call) end)))
  end

  # What the code depends on that has a use. Without any way there, nothing says
  # that it runs.
  defp at(needs, use) do
    case for at <- use.at, of = needs[at], do: of do
      [] -> [{1, nil, :other, nowhere()}]
      found -> Enum.reduce(found, &both/2)
    end
  end

  # The ways by where they start, also those on through code that the chain has
  # not gone through because it only leads to what it had come to before.
  defp onward([], _graph, onward), do: onward

  defp onward(ways, graph, onward) do
    onward = Map.merge(onward, Enum.group_by(ways, &elem(&1, 0), &Tuple.delete_at(&1, 0)))

    new =
      for {_, to, _, _} <- ways,
          not is_map_key(onward, to),
          graph.leads?.(id(to)),
          uniq: true,
          do: to

    onward = Enum.reduce(new, onward, &Map.put(&2, &1, []))
    new |> Enum.flat_map(graph.goes_on) |> onward(graph, onward)
  end

  defp in_order({from, ways}),
    do: {from, Enum.sort_by(ways, fn {to, only, _step} -> {to, only && elem(only, 2)} end)}

  @doc "The id of the method that `at` names."
  @spec id(at()) :: String.t()
  def id({_place, id}), do: id
  def id(id), do: id

  defp only?(%{condition: [{:goes_to, _, _, _}]}), do: true
  defp only?(_way), do: false

  # By method the calls that every way to it goes over, each with the classes
  # that lead there and all that it may go to: a call of one method, or those of
  # several methods that name the same one. Each method comes after those that
  # lead to it, and again only where the code leads back.
  defp needs(onward, start) do
    {order, _seen} = order(start, onward, {[], MapSet.new()})
    needs(MapSet.new([start]), order, onward, %{start => []})
  end

  defp needs(next, order, onward, needs) do
    {next, needs} =
      for n <- order, reduce: {next, needs} do
        {next, needs} ->
          if n in next, do: pass(n, onward, {MapSet.delete(next, n), needs}), else: {next, needs}
      end

    if MapSet.size(next) == 0, do: needs, else: needs(next, order, onward, needs)
  end

  defp pass(n, onward, state) do
    for {to, only, _call} <- Map.get(onward, n, []), reduce: state do
      {next, needs} ->
        needed = needed(needs[n], only)
        both = if of = needs[to], do: both(of, needed), else: needed

        if both == needs[to],
          do: {next, needs},
          else: {MapSet.put(next, to), Map.put(needs, to, both)}
    end
  end

  # Depth first, each method before what it leads to alone.
  defp order(n, onward, {order, seen}) do
    if n in seen do
      {order, seen}
    else
      to = Map.get(onward, n, [])

      {order, seen} =
        Enum.reduce(to, {order, MapSet.put(seen, n)}, &order(elem(&1, 0), onward, &2))

      {[n | order], seen}
    end
  end

  # The last call comes first. Each has how many there are up to it, the method
  # that makes it (nil: several), the one that it names, and where it may go.
  defp needed(needs, nil), do: needs
  defp needed(needs, {:goes_to, by, to, ways}), do: [{depth(needs) + 1, by, to, ways} | needs]

  defp depth([]), do: 0
  defp depth([{depth, _, _, _} | _]), do: depth

  # What both of two ways go over. If only one of them depends on another call too,
  # the code gets there by the other. If both do, or if a call leads there by one
  # class on the one and by another on the other, nothing says so (`:other`):
  # `open` has whether each depends on another one so far, `:alike` if it is
  # the same which of them does.
  defp both(a, b, open \\ {false, false})
  defp both(same, same, {true, true}), do: [{depth(same) + 1, nil, :other, nowhere()} | same]
  defp both(same, same, _open), do: same

  defp both([{n, by, to, ways} | a], [{n, by2, to, ways2} | b], open) do
    rest = both(a, b, if(ways == ways2, do: open, else: alike(open)))
    [{depth(rest) + 1, if(by == by2, do: by), to, either(ways, ways2)} | rest]
  end

  defp both(a, b, open) do
    {a2, open_a} = if depth(a) >= depth(b), do: {tl(a), open?(hd(a))}, else: {a, false}
    {b2, open_b} = if depth(b) >= depth(a), do: {tl(b), open?(hd(b))}, else: {b, false}
    both(a2, b2, opened(open, open_a, open_b))
  end

  defp alike({false, false}), do: :alike
  defp alike(:alike), do: :alike
  defp alike(_open), do: {true, true}

  defp opened(:alike, a, b), do: if(a or b, do: {true, true}, else: :alike)
  defp opened({a, b}, a2, b2), do: {a or a2, b or b2}

  defp open?({_depth, _by, _to, ways}), do: some?(ways)

  # Of a call, the first names of the classes that it leads there by, these by
  # their methods, and all that it may run.
  defp some?({_names, ids, all}), do: MapSet.size(ids) < MapSet.size(all)
  defp nowhere, do: {[], MapSet.new(), MapSet.new([:other])}

  defp either({names, ids, all}, {names2, ids2, all2}) do
    names = (names ++ names2) |> Enum.sort() |> Enum.dedup() |> Enum.take(@max_names)
    # Most often `all` is one and the same.
    all = if all == all2, do: all, else: MapSet.union(all, all2)
    {names, MapSet.union(ids, ids2), all}
  end

  # Conditions in words, those of calls each once.
  defp said(conditions, needed) when is_list(conditions) do
    {said, _} =
      Enum.flat_map_reduce(conditions, [], fn
        {:goes_to, by, to, _way}, before ->
          said = List.wrap(said_of(needed[{by, to}] || needed[to]))
          {said -- before, said ++ before}

        condition, before ->
          {[condition], before}
      end)

    said
  end

  defp said(condition, _needed), do: condition

  defp said_of(nil), do: nil

  defp said_of({names, ids, _all} = ways) do
    others = MapSet.size(ids) - @max_names + 1
    {first, last} = Enum.split(names, -1)
    last = if length(names) == @max_names and others > 1, do: "#{others} others", else: hd(last)
    names = if first == [], do: last, else: "#{Enum.join(first, ", ")} or #{last}"
    if some?(ways), do: "if the call goes to " <> names
  end
end
