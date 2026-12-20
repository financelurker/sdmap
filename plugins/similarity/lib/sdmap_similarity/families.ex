# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSimilarity.Families do
  @moduledoc """
  Families of data structures: groups that hold the same data, such as an
  entity, its table, a DTO and a protobuf message of one record.

  The structures are joined by edges: the estimated pairs (with their
  value) and the pairs that facts join (`maps` and `copies` links between
  two structures, value 100). The strongest edges join first, as in
  Kruskal's algorithm for a maximum spanning tree, ties by the ids of
  their ends; an edge that would make a family larger than #{20}
  structures is left out, so that one chain of weak likenesses cannot
  pull a large part of the map into one family.

  A family has at least #{3} structures (two are a pair, which `similar`
  already says) and at least one estimated edge in its tree (otherwise
  facts already say all of it). Its value is that of its weakest tree
  edge: the family holds together down to that value.

  Its **meanings** are the fields that the pairs of all its edges join,
  directly or through other fields: one meaning per group, with the
  fields of each structure in it. A meaning is named by the field name
  that most of its fields have (ties by name).
  """

  @max_members 20
  @min_members 3

  @typedoc """
  An edge: its value, its two ends (sorted), whether it is estimated, and
  its field pairs, the field of the first end first.
  """
  @type edge :: %{
          value: 0..100,
          ends: {String.t(), String.t()},
          estimated: boolean(),
          pairs: [{String.t(), String.t()}]
        }

  @typedoc "A family: its structures (sorted), its value and its meanings."
  @type t :: %{
          elements: [String.t()],
          value: 0..100,
          meanings: [%{name: String.t(), fields: [{String.t(), String.t()}]}]
        }

  @doc "The families that the edges form, sorted by their elements."
  @spec all([edge()]) :: [t()]
  def all(edges) do
    sorted = Enum.sort_by(edges, &{-&1.value, &1.ends})

    {parents, _sizes, tree} =
      Enum.reduce(sorted, {%{}, %{}, []}, fn edge, {parents, sizes, tree} ->
        {a, b} = edge.ends
        ra = root(parents, a)
        rb = root(parents, b)
        size_a = Map.get(sizes, ra, 1)
        size_b = Map.get(sizes, rb, 1)

        if ra == rb or size_a + size_b > @max_members do
          {parents, sizes, tree}
        else
          # The smaller id stays the root, so the result does not depend on
          # the order of equal edges.
          {keep, drop} = Enum.min_max([ra, rb])

          {Map.put(parents, drop, keep), Map.put(sizes, keep, size_a + size_b), [edge | tree]}
        end
      end)

    members = tree |> Enum.flat_map(&Tuple.to_list(&1.ends)) |> Enum.uniq()
    groups = Enum.group_by(members, &root(parents, &1))
    tree_by_group = Enum.group_by(tree, &root(parents, elem(&1.ends, 0)))

    for {group, ids} <- groups,
        length(ids) >= @min_members,
        group_tree = tree_by_group[group],
        Enum.any?(group_tree, & &1.estimated) do
      ids = Enum.sort(ids)
      inside = MapSet.new(ids)

      family_edges =
        Enum.filter(edges, fn %{ends: {a, b}} ->
          MapSet.member?(inside, a) and MapSet.member?(inside, b)
        end)

      %{
        elements: ids,
        value: group_tree |> Enum.map(& &1.value) |> Enum.min(),
        meanings: meanings(family_edges)
      }
    end
    |> Enum.sort_by(& &1.elements)
  end

  # The meanings: groups of {element, field} joined by the field pairs.
  defp meanings(edges) do
    links =
      for %{ends: {a, b}, pairs: pairs} <- edges,
          {fa, fb} <- pairs,
          do: {{a, fa}, {b, fb}}

    nodes = links |> Enum.flat_map(&Tuple.to_list/1) |> Enum.uniq()
    parents = links |> Enum.sort() |> Enum.reduce(%{}, &join(&2, &1))

    nodes
    |> Enum.group_by(&root(parents, &1))
    |> Map.values()
    |> Enum.map(fn fields ->
      fields = Enum.sort(fields)
      %{name: name(fields), fields: fields}
    end)
    |> Enum.sort_by(&{-length(&1.fields), &1.name, &1.fields})
  end

  defp name(fields) do
    fields
    |> Enum.map(&elem(&1, 1))
    |> Enum.frequencies()
    |> Enum.min_by(fn {name, count} -> {-count, name} end)
    |> elem(0)
  end

  defp join(parents, {a, b}) do
    ra = root(parents, a)
    rb = root(parents, b)

    if ra == rb do
      parents
    else
      {keep, drop} = Enum.min_max([ra, rb])
      Map.put(parents, drop, keep)
    end
  end

  defp root(parents, x) do
    case Map.fetch(parents, x) do
      {:ok, ^x} -> x
      {:ok, parent} -> root(parents, parent)
      :error -> x
    end
  end
end
