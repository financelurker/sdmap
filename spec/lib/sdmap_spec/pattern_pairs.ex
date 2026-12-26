# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmapSpec.PatternPairs do
  @moduledoc """
  All pairs of contracts whose addresses meet by the rules of
  `SdmapSpec.Pattern.overlap/3`, found without comparing each with each.

  The addresses are put into a prefix tree, in which equal beginnings are
  one path. The tree is then walked against itself: from two nodes that
  addresses can reach together to the next two, so that a beginning that
  no other address meets ends the search for all addresses below it. A
  wildcard waits at its node while the other side runs on.

  Two addresses can meet by a `:suffix` only below the same constant
  folder at the same distance from their end, so there is one more tree
  for each such folder and distance, of what follows the folder.

  For most addresses the steps grow with their number. They do not where
  many beginnings meet and the whole addresses do not, such as
  `${base}/a/{}`, `${base}/b/{}`, …: each may stand for `/a/b/…`. Then the
  trees are built from the last segment to the first. If that takes too
  many steps as well, `find/2` gives up and the caller compares all pairs.
  The limit counts steps, not time, so that the answer is always the same.
  """

  alias SdmapSpec.Pattern

  # Steps of a walk for each node of its trees, and those that small trees
  # may take in any case. Addresses that do not cross each other need less
  # than 5 for a node.
  @steps_per_node 10
  @least_steps 10_000

  # The segments of a path that has trees for its suffixes: their size
  # grows with the square of it.
  @max_segments 100

  @typedoc "A node of a tree: its number, the keys that end there, and the nodes by the next token."
  @type tree :: {non_neg_integer(), [term()], %{token() => tree()}}

  # A path as tokens: `:separator` before each segment, its characters and
  # wildcards, and `:any` for any number of segments.
  @typep token :: :separator | :any | :star | :one | char()

  @doc """
  The pairs `{a, b, basis}` with `a < b` of the keys whose addresses meet,
  sorted, with the basis of `SdmapSpec.Pattern.best_overlap/3`. The keys
  must differ. `:too_many` if the search takes too many steps.

      iex> SdmapSpec.PatternPairs.find("http", [{1, ["GET /a/{}"]}, {2, ["ANY /a/x"]}, {3, ["GET /b"]}])
      {:ok, [{1, 2, :pattern}]}
      iex> SdmapSpec.PatternPairs.find("file", [{1, ["/out/orders/{}.csv"]}, {2, ["/in/orders/{}.csv"]}])
      {:ok, [{1, 2, :suffix}]}
  """
  @spec find(String.t(), [{key, [String.t()]}]) ::
          {:ok, [{key, key, Pattern.basis()}]} | :too_many
        when key: term()
  def find(technology, rows) when is_binary(technology) and is_list(rows) do
    paths = paths(technology, rows)

    with {:ok, found} <- search(technology, paths, paths) do
      {:ok, best(for {a, b, basis} <- found, a != b, do: {min(a, b), max(a, b), basis})}
    end
  end

  @doc """
  The pairs `{a, b}` of the addresses `as` and `bs` that meet by
  `SdmapSpec.Pattern.overlap/3`, sorted. Where the search takes too many
  steps, it compares each of `as` with each of `bs`.

      iex> SdmapSpec.PatternPairs.between("http", ["ANY /a/**", "GET /b"], ["GET /a/x", "GET /a/y"])
      [{"ANY /a/**", "GET /a/x"}, {"ANY /a/**", "GET /a/y"}]
  """
  @spec between(String.t(), [String.t()], [String.t()]) :: [{String.t(), String.t()}]
  def between(technology, as, bs) when is_binary(technology) and is_list(as) and is_list(bs) do
    {as, bs} = {Enum.uniq(as), Enum.uniq(bs)}
    rows = fn addresses -> paths(technology, Enum.map(addresses, &{&1, [&1]})) end

    case search(technology, rows.(as), rows.(bs)) do
      {:ok, found} -> found |> Enum.map(fn {a, b, _} -> {a, b} end) |> Enum.sort() |> Enum.dedup()
      :too_many -> Enum.sort(for a <- as, b <- bs, Pattern.overlap(technology, a, b), do: {a, b})
    end
  end

  defp paths(technology, rows) do
    for {key, addresses} <- rows,
        address <- addresses,
        {root, segments} <- List.wrap(Pattern.parts(technology, address)),
        do: {key, root, segments}
  end

  defp search(technology, as, bs) do
    with {:ok, suffixes} <- suffixes(technology, as, bs),
         {:ok, patterns} <- patterns(as, bs),
         do: {:ok, patterns ++ suffixes}
  end

  # Of a pair that meets in several ways, `:pattern` comes first.
  defp best(pairs), do: pairs |> Enum.sort() |> Enum.dedup_by(fn {a, b, _} -> {a, b} end)

  ## The whole patterns

  defp patterns(as, bs) do
    with :too_many <- meet(as, bs, & &1), do: meet(as, bs, &Enum.reverse/1)
  end

  # Addresses meet below the same root; the method `ANY` meets each other.
  defp meet(as, bs, order) do
    trees = fn paths ->
      trees(for {key, root, segments} <- paths, do: {root, {tokens(order.(segments)), key}})
    end

    left = trees.(as)
    right = if as == bs, do: left, else: trees.(bs)

    walk_all(
      for({i, a} <- left, {j, b} <- right, i == j or "ANY" in [i, j], do: {a, b}),
      :pattern
    )
  end

  ## The suffixes of files

  defp suffixes("file", as, bs) do
    if Enum.any?(as ++ bs, fn {_, _, segments} -> length(segments) > @max_segments end) do
      :too_many
    else
      left = folders(as)
      right = if as == bs, do: left, else: folders(bs)
      walk_all(for({folder, a} <- left, b = right[folder], do: {a, b}), :suffix)
    end
  end

  defp suffixes(_technology, _as, _bs), do: {:ok, []}

  defp folders(paths) do
    paths
    |> Enum.flat_map(fn {key, _, segments} ->
      segments |> Enum.reverse() |> below_folders(0, [], key)
    end)
    |> trees()
  end

  # What follows each constant folder, by the folder and its distance from
  # the end, up to the last `**`.
  defp below_folders([segment | rest], distance, after_it, key) when segment != :any do
    more = below_folders(rest, distance + 1, [segment | after_it], key)

    if distance > 0 and Enum.all?(segment, &is_integer/1),
      do: [{{distance, segment}, {tokens(after_it), key}} | more],
      else: more
  end

  defp below_folders(_segments, _distance, _after_it, _key), do: []

  ## Trees

  defp tokens(segments) do
    Enum.flat_map(segments, fn
      :any -> [:any]
      segment -> [:separator | segment]
    end)
  end

  # The trees by what their entries share.
  defp trees(entries) do
    entries
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {shared, entries} -> {shared, tree(entries)} end)
  end

  # The tree with the number of its nodes.
  defp tree(entries), do: node(entries, 0)

  defp node(entries, number) do
    {ends, longer} = Enum.split_with(entries, &match?({[], _}, &1))

    {children, next} =
      longer
      |> Enum.group_by(fn {[token | _], _} -> token end, fn {[_ | rest], key} -> {rest, key} end)
      |> Enum.map_reduce(number + 1, fn {token, below}, next ->
        {child, next} = node(below, next)
        {{token, child}, next}
      end)

    {{number, for({_, key} <- ends, do: key), Map.new(children)}, next}
  end

  ## Walking two trees at once

  defp walk_all(pairs_of_trees, basis) do
    {:ok, Enum.flat_map(pairs_of_trees, fn {a, b} -> walk(a, b, basis) end)}
  catch
    :too_many -> :too_many
  end

  defp walk({a, size_a}, {b, size_b}, basis) do
    limit = max(@least_steps, @steps_per_node * (size_a + size_b))
    {found, _seen, _limit} = step(:both, a, b, {[], %{}, limit})

    for {keys, others} <- found, k <- keys, l <- others, do: {k, l, basis}
  end

  # Each two nodes are visited once in each mode: `:both` sides go on
  # together, or the first one waits behind a wildcard (`:star`, `:any`)
  # that takes what the second one runs through. `side` says whether the
  # one that waits is of the `:left` or the `:right` tree.
  defp step(mode, {i, _, _} = a, {j, _, _} = b, {found, seen, limit} = acc) do
    visit = {mode, i, j}

    cond do
      is_map_key(seen, visit) -> acc
      map_size(seen) >= limit -> throw(:too_many)
      true -> go(mode, a, b, {found, Map.put(seen, visit, []), limit})
    end
  end

  defp go(:both, {_, keys, next_a} = a, {_, others, next_b} = b, {found, seen, limit}) do
    found = if keys != [] and others != [], do: [{keys, others} | found], else: found

    acc = same(next_a, next_b, {found, seen, limit})
    acc = one(next_a, next_b, :left, acc)
    acc = one(next_b, next_a, :right, acc)
    acc = star(next_a, b, :left, acc)
    acc = star(next_b, a, :right, acc)
    acc = any(next_a, b, :left, acc)
    any(next_b, a, :right, acc)
  end

  defp go({:star, side} = mode, waiting, {_, _, next} = other, acc) do
    Enum.reduce(next, both(side, waiting, other, acc), fn
      {token, _}, acc when token in [:separator, :any] -> acc
      {_, child}, acc -> step(mode, waiting, child, acc)
    end)
  end

  defp go({:any, side} = mode, waiting, {_, _, next} = other, acc) do
    Enum.reduce(next, both(side, waiting, other, acc), fn {_, child}, acc ->
      step(mode, waiting, child, acc)
    end)
  end

  defp both(:left, a, b, acc), do: step(:both, a, b, acc)
  defp both(:right, b, a, acc), do: step(:both, a, b, acc)

  # The same token on both sides, looked up from the side with fewer.
  defp same(next_a, next_b, acc) when map_size(next_a) > map_size(next_b),
    do: common(next_b, next_a, :right, acc)

  defp same(next_a, next_b, acc), do: common(next_a, next_b, :left, acc)

  defp common(fewer, more, side, acc) do
    Enum.reduce(fewer, acc, fn {token, child}, acc ->
      case more do
        %{^token => other} when token not in [:star, :any] -> both(side, child, other, acc)
        _ -> acc
      end
    end)
  end

  # One character of any kind.
  defp one(%{one: child}, others, side, acc) do
    Enum.reduce(others, acc, fn
      {token, other}, acc when is_integer(token) -> both(side, child, other, acc)
      _, acc -> acc
    end)
  end

  defp one(_next, _others, _side, acc), do: acc

  defp star(%{star: child}, other, side, acc), do: step({:star, side}, child, other, acc)
  defp star(_next, _other, _side, acc), do: acc

  # Any segments: none, or whole ones from here on.
  defp any(%{any: child}, {_, _, next} = other, side, acc) do
    next
    |> Map.take([:separator, :any])
    |> Enum.reduce(both(side, child, other, acc), fn {_, segment}, acc ->
      step({:any, side}, child, segment, acc)
    end)
  end

  defp any(_next, _other, _side, acc), do: acc
end
