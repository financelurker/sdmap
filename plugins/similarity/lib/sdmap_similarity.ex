# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSimilarity do
  @moduledoc """
  Inferencer `similarity`: estimates which data structures of a map are
  alike, across technologies (Java classes and records, tables, Protocol
  Buffers messages), by classical schema matching without training
  (`SdmapSimilarity.Matcher`). It only runs if the configuration lists it:

      "inferencers": [{"type": "similarity"}]

  For each pair of structures whose value is at least #{50} (0.50), an
  estimate of kind `similar` with method `schema_matching`, the model
  `rules <version>`, and the attributes

    * `fields`: the field pairs, each with `first` (the field of the first
      element, by id), `second` and its `value`, sorted
    * `signals`: what the value comes from, `fields` (the share of the
      fields that the pairs cover) and `name` (the overlap of the
      structure names), each from 0 to 100

  Pairs that facts already join (`maps`, `copies` or `represents` links
  between them) get no estimate: they are known.

  Groups of structures that hold the same data get an estimate of kind
  `family` (see `SdmapSimilarity.Families`), with the same method and model,
  the value of its weakest join and the attribute `meanings`: the fields
  that hold one meaning, each as `name` and `fields`, a list of
  `element` (an id) and `field`, sorted by element and field; the
  meanings with the most fields first, then by name.

  Not every pair is compared. Candidates share a field or name token; in a
  map of more than #{20} structures, only tokens that at most half of the
  structures have count. Each structure keeps its #{25} candidates that
  share the most such tokens.
  """

  @behaviour SdmapSdk.Inferencer

  alias SdmapSdk.{Diagnostic, Inference, Inferencer.Result}
  alias SdmapSimilarity.{Families, Matcher, Names, Structures}

  @threshold 50
  @max_candidates 25
  @small_map 20
  @rules_version "1"
  @fact_links ~w(maps copies represents)

  @impl true
  def type, do: "similarity"

  @impl true
  def sdk_version, do: "0.1.0"

  @impl true
  def validate_options(options) when map_size(options) == 0, do: :ok

  def validate_options(options),
    do:
      {:error,
       for(
         key <- options |> Map.keys() |> Enum.sort(),
         do: {"/" <> key, "is not an option of the similarity inferencer"}
       )}

  @doc "The model name in each estimate: the rules and the dictionary version."
  @spec model() :: String.t()
  def model, do: "rules #{@rules_version}, dictionary #{Names.version()}"

  @impl true
  def infer(input) do
    structures = Structures.all(input.elements, input.links)
    weights = Matcher.weights(structures)
    by_id = Map.new(structures, &{&1.id, &1})
    known = known_pairs(input.links)

    {candidates, cut} = candidates(structures)

    rated =
      for {a, b} <- candidates,
          not MapSet.member?(known, {a, b}),
          rating = Matcher.rate(by_id[a], by_id[b], weights),
          rating.value >= @threshold,
          do: {a, b, rating}

    similar = for {a, b, rating} <- rated, do: inference(a, b, rating)

    edges =
      for({a, b, rating} <- rated, do: estimated_edge(a, b, rating)) ++
        proven_edges(input.links, by_id)

    families = for f <- Families.all(edges), do: family(f)

    {:ok,
     %Result{
       inferences: Enum.sort_by(similar ++ families, & &1.id),
       diagnostics: limited(structures, cut)
     }}
  end

  # What the limits left out of the comparison.
  defp limited(structures, cut) do
    wide = Enum.count(structures, & &1.cut)

    for {n, what} <- [
          {wide, "structures have more than #{Structures.max_fields()} fields: only these count"},
          {cut, "structures are compared with the #{@max_candidates} most alike in names only"}
        ],
        n > 0,
        do: Diagnostic.warning(:limit_exceeded, "#{n} #{what}")
  end

  defp estimated_edge(a, b, rating),
    do: %{
      value: rating.value,
      ends: {a, b},
      estimated: true,
      pairs: for({first, second, _} <- rating.pairs, do: {first, second})
    }

  # The pairs of structures that maps and copies links join, with their
  # field pairs (`field`/`column` of maps, `from`/`to` of copies).
  defp proven_edges(links, structures) do
    for %{type: type, from: from, to: to} = l <- links,
        type in ["maps", "copies"],
        from != to,
        Map.has_key?(structures, from) and Map.has_key?(structures, to) do
      pairs = l.attributes["fields"] |> List.wrap() |> Enum.map(&field_pair(type, &1))
      pairs = pairs |> Enum.reject(&is_nil/1) |> Enum.uniq()
      ends = Enum.min_max([from, to])
      %{value: 100, ends: ends, estimated: false, pairs: oriented(pairs, ends == {from, to})}
    end
  end

  # The pairs with the field of the first end (by id) first.
  defp oriented(pairs, true), do: Enum.sort(pairs)
  defp oriented(pairs, false), do: pairs |> Enum.map(fn {x, y} -> {y, x} end) |> Enum.sort()

  defp field_pair("maps", %{"field" => f, "column" => c}) when is_binary(f) and is_binary(c),
    do: {f, c}

  defp field_pair("copies", %{"from" => f, "to" => t}) when is_binary(f) and is_binary(t),
    do: {f, t}

  defp field_pair(_type, _pair), do: nil

  defp family(f) do
    Inference.new("family", f.elements, f.value, "schema_matching", model(), %{
      "meanings" =>
        for m <- f.meanings do
          %{
            "name" => m.name,
            "fields" => for({e, field} <- m.fields, do: %{"element" => e, "field" => field})
          }
        end
    })
  end

  defp inference(a, b, rating) do
    Inference.new("similar", [a, b], rating.value, "schema_matching", model(), %{
      "fields" =>
        for(
          {first, second, value} <- rating.pairs,
          do: %{"first" => first, "second" => second, "value" => value}
        ),
      "signals" => %{"fields" => rating.signals.fields, "name" => rating.signals.name}
    })
  end

  # Element pairs that a fact joins, in both orders sorted.
  defp known_pairs(links) do
    for l <- links, l.type in @fact_links, into: MapSet.new(), do: Enum.min_max([l.from, l.to])
  end

  # Pairs `{a, b}` with `a < b` worth comparing (see the module doc), sorted,
  # and how many structures have more candidates than are compared.
  defp candidates(structures) do
    n = length(structures)
    tokens = Map.new(structures, &{&1.id, structure_tokens(&1)})

    frequency =
      tokens |> Map.values() |> Enum.flat_map(&MapSet.to_list/1) |> Enum.frequencies()

    common = if n <= @small_map, do: n, else: div(n, 2)

    index =
      for {id, set} <- tokens,
          token <- set,
          frequency[token] <= common,
          reduce: %{} do
        acc -> Map.update(acc, token, [id], &[id | &1])
      end

    found =
      for s <- structures do
        shared =
          for token <- tokens[s.id], other <- Map.get(index, token, []), other != s.id, do: other

        shared
        |> Enum.frequencies()
        |> Enum.sort_by(fn {other, count} -> {-count, other} end)
        |> Enum.map(fn {other, _} -> Enum.min_max([s.id, other]) end)
        |> Enum.split(@max_candidates)
      end

    {found |> Enum.flat_map(&elem(&1, 0)) |> Enum.uniq() |> Enum.sort(),
     Enum.count(found, &(elem(&1, 1) != []))}
  end

  defp structure_tokens(s),
    do: MapSet.new(s.tokens ++ Enum.flat_map(s.fields, & &1.tokens))
end
