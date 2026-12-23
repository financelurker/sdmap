# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.Steps do
  @moduledoc """
  The steps that Java and javac write as several nodes of a control flow
  (`SdmapJavaArchive.ControlFlow`), in the format of the attribute `steps`
  of the specification, all of the layer `java`:

    * `iteration`: a loop over elements. Its `head` is the decision with
      `for_each`; its nodes are that and the ones that only walk the
      elements: the call that makes the iterator, the merge before the
      head, `hasNext()` and `next()`.
    * `mechanics`: the null check (`Objects.requireNonNull`) that javac
      adds before a method reference on an object (`repo::save`). A check
      that the source writes itself is no mechanics.

  Everything is a pure function of the control flow.
  """

  @has_next ~w(hasNext hasMoreElements)
  @next ~w(next nextElement)
  @iterators ~w(Ljava/util/Iterator; Ljava/util/ListIterator; Ljava/util/Enumeration;)
  @null_check "java.util.Objects#requireNonNull(Ljava/lang/Object;)Ljava/lang/Object;"

  @doc "The steps of a control flow, sorted by their nodes; no two share a node."
  @spec of(map() | nil) :: [map()]
  def of(nil), do: []

  def of(%{"nodes" => nodes, "edges" => edges}) do
    raw = List.to_tuple(nodes)
    succ = Enum.group_by(edges, & &1["from"], & &1["to"])
    pred = Enum.group_by(edges, & &1["to"], & &1["from"])

    for(i <- 0..(tuple_size(raw) - 1)//1, step = step(elem(raw, i), i, raw, succ, pred), do: step)
    |> Enum.reduce({[], MapSet.new()}, &apart/2)
    |> elem(0)
    |> Enum.sort_by(& &1["nodes"])
  end

  # A node goes to the first step that has it.
  defp apart(step, {steps, taken}) do
    case Enum.reject(step["nodes"], &MapSet.member?(taken, &1)) do
      [_ | _] = nodes ->
        {[%{step | "nodes" => nodes} | steps], MapSet.union(taken, MapSet.new(nodes))}

      [] ->
        {steps, taken}
    end
  end

  defp step(%{"kind" => "decision", "for_each" => _}, i, raw, succ, pred) do
    case walking(i, raw, succ, pred) do
      [] -> nil
      walk -> "iteration" |> new([i | walk]) |> Map.put("head", i)
    end
  end

  defp step(%{"kind" => "call", "method" => @null_check} = check, i, raw, succ, _pred) do
    with j when j != nil <- only(succ, i),
         %{"lambda" => true, "method" => key} = reference <- elem(raw, j),
         false <- String.contains?(key, "#lambda$"),
         true <- reference["on"] == check |> Map.get("from", [nil]) |> hd() do
      new("mechanics", [i])
    else
      _ -> nil
    end
  end

  defp step(_node, _i, _raw, _succ, _pred), do: nil

  defp new(kind, nodes),
    do: %{"layer" => "java", "kind" => kind, "nodes" => nodes |> Enum.sort() |> Enum.dedup()}

  # The nodes around a loop's head `i` that only walk the elements: the
  # `hasNext()` before it, the merge before that and the `iterator()`
  # before the merge, and the `next()` first in the body.
  defp walking(i, raw, succ, pred) do
    before = only(pred, i)
    has_next = if call_named?(raw, before, @has_next), do: before
    merge = merge_at(raw, if(has_next, do: only(pred, has_next), else: before))
    iterators = for j <- Map.get(pred, merge, []), iterator_call?(elem(raw, j)), do: j
    next = Enum.find_value(Map.get(succ, i, []), &first_call(&1, raw, succ))
    next = if call_named?(raw, next, @next), do: next
    Enum.reject([has_next, merge, next | iterators], &is_nil/1)
  end

  defp only(map, k) do
    case Enum.uniq(Map.get(map, k, [])) do
      [j] -> j
      _ -> nil
    end
  end

  defp merge_at(_raw, nil), do: nil
  defp merge_at(raw, j), do: if(elem(raw, j)["kind"] == "merge", do: j)

  # The first call from node `j` on, past reads of fields; none if the
  # reads lead back to one of them.
  defp first_call(j, raw, succ, seen \\ [])
  defp first_call(nil, _raw, _succ, _seen), do: nil

  defp first_call(j, raw, succ, seen) do
    case elem(raw, j) do
      %{"kind" => "read"} ->
        if j in seen, do: nil, else: first_call(only(succ, j), raw, succ, [j | seen])

      %{"kind" => "call"} ->
        j

      _ ->
        nil
    end
  end

  defp call_named?(_raw, nil, _names), do: false

  defp call_named?(raw, j, names) do
    case elem(raw, j) do
      %{"kind" => "call", "method" => key} -> name(key) in names
      _ -> false
    end
  end

  defp name(key),
    do: key |> String.split("#") |> List.last() |> String.split("(", parts: 2) |> hd()

  defp iterator_call?(%{"kind" => "call", "method" => key}),
    do: Enum.any?(@iterators, &String.ends_with?(key, ")" <> &1))

  defp iterator_call?(_node), do: false
end
