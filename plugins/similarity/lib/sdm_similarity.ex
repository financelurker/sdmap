# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmSimilarity do
  @moduledoc """
  Inferencer `similarity`: estimates which data structures of a map are
  alike, across technologies (Java classes and records, tables, Protocol
  Buffers messages), by classical schema matching without training
  (`SdmSimilarity.Matcher`). It only runs if the configuration lists it:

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

  Not every pair is compared. Candidates share a field or name token; in a
  map of more than #{20} structures, only tokens that at most half of the
  structures have count. Each structure keeps its #{25} candidates that
  share the most such tokens.
  """

  @behaviour SdmSdk.Inferencer

  alias SdmSdk.{Inference, Inferencer.Result}
  alias SdmSimilarity.{Matcher, Names, Structures}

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

    inferences =
      for {a, b} <- candidates(structures),
          not MapSet.member?(known, {a, b}),
          rating = Matcher.rate(by_id[a], by_id[b], weights),
          rating.value >= @threshold,
          do: inference(a, b, rating)

    {:ok, %Result{inferences: Enum.sort_by(inferences, & &1.id)}}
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

  # Pairs `{a, b}` with `a < b` worth comparing (see the module doc), sorted.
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

    structures
    |> Enum.flat_map(fn s ->
      shared =
        for token <- tokens[s.id], other <- Map.get(index, token, []), other != s.id, do: other

      shared
      |> Enum.frequencies()
      |> Enum.sort_by(fn {other, count} -> {-count, other} end)
      |> Enum.take(@max_candidates)
      |> Enum.map(fn {other, _} -> Enum.min_max([s.id, other]) end)
    end)
    |> Enum.uniq()
    |> Enum.sort()
  end

  defp structure_tokens(s),
    do: MapSet.new(s.tokens ++ Enum.flat_map(s.fields, & &1.tokens))
end
