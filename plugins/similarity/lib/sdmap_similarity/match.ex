# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSimilarity.Match do
  @rules_version "1"
  @basis_value %{"pattern" => 60, "suffix" => 30}
  @per_shared_segment 10
  @max_shared_bonus 30
  @namespace_bonus 10
  @per_further_candidate 5
  @max_candidate_penalty 30

  @moduledoc """
  Inferencer `match`: estimates how likely two contracts that a `matches`
  link joins (see the specification's "Matching contracts") meet at run
  time, such as a folder that one system writes and another one watches.
  It only runs if the configuration lists it:

      "inferencers": [{"type": "match"}]

  For each `matches` link, an estimate of kind `match` with method
  `pattern_rules`, the model `rules <version>`, the two contracts as its
  elements and a value from 0 to 100 by fixed rules:

    * the link's `basis`: #{@basis_value["pattern"]} for `pattern` (the
      whole patterns overlap), #{@basis_value["suffix"]} for `suffix`
      (only their ends do, as for files that systems mount under
      different paths)
    * plus #{@per_shared_segment} for each constant segment that both
      paths have at the same place (from the start for `pattern`, from
      the end for `suffix`), at most #{@max_shared_bonus}:
      `/exchange/invoices/{}.xml` and `/exchange/invoices/*.xml` share two
    * plus #{@namespace_bonus} if both contracts name the same namespace
      (not `null`)
    * minus #{@per_further_candidate} for each further candidate: the
      contract of the pair with the most `matches` links counts, so that
      a pattern that meets many contracts makes each meeting less likely;
      at most #{@max_candidate_penalty}

  A link without one of these bases gets no estimate. The value is kept
  between 0 and 100. The attributes say what it comes from: `basis`,
  `shared_segments`, `namespace` (`equal` or `none`) and `candidates`.

  The numbers are named once, in this module, and are part of the model:
  a change of them is a new rules version.
  """

  @behaviour SdmapSdk.Inferencer

  alias SdmapSdk.{Inference, Inferencer.Result}
  alias SdmapSpec.Pattern

  @impl true
  def type, do: "match"

  @impl true
  def sdk_version, do: "0.1.0"

  @impl true
  def validate_options(options) when map_size(options) == 0, do: :ok

  def validate_options(options),
    do:
      {:error,
       for(
         key <- options |> Map.keys() |> Enum.sort(),
         do: {"/" <> key, "is not an option of the match inferencer"}
       )}

  @doc "The model name in each estimate."
  @spec model() :: String.t()
  def model, do: "rules #{@rules_version}"

  @impl true
  def infer(input) do
    by_id = Map.new(input.elements, &{&1.id, &1})

    matches =
      for %{type: "matches", from: a, to: b} = l <- input.links,
          Map.has_key?(by_id, a) and Map.has_key?(by_id, b),
          a != b,
          Map.has_key?(@basis_value, l.attributes["basis"]),
          uniq: true,
          do: {Enum.min([a, b]), Enum.max([a, b]), l.attributes["basis"]}

    candidates =
      matches
      |> Enum.flat_map(fn {a, b, _} -> [a, b] end)
      |> Enum.frequencies()

    inferences =
      for {a, b, basis} <- Enum.sort(matches),
          do: estimate(by_id[a], by_id[b], basis, max(candidates[a], candidates[b]))

    {:ok, %Result{inferences: Enum.sort_by(inferences, & &1.id)}}
  end

  defp estimate(a, b, basis, candidates) do
    shared = shared_segments(a, b, basis)
    namespace = namespace(a, b)

    value =
      @basis_value[basis] +
        min(shared * @per_shared_segment, @max_shared_bonus) +
        if(namespace == "equal", do: @namespace_bonus, else: 0) -
        min((candidates - 1) * @per_further_candidate, @max_candidate_penalty)

    Inference.new("match", [a.id, b.id], value |> max(0) |> min(100), "pattern_rules", model(), %{
      "basis" => basis,
      "shared_segments" => shared,
      "namespace" => namespace,
      "candidates" => candidates
    })
  end

  # The most constant segments that any path of one contract shares with
  # any of the other at the same place: from the start if the whole
  # patterns overlap, else from the end.
  defp shared_segments(a, b, basis) do
    for pa <- Pattern.contract_paths(a.attributes),
        pb <- Pattern.contract_paths(b.attributes),
        reduce: 0 do
      best -> max(best, shared(segments(pa), segments(pb), basis))
    end
  end

  defp shared(sa, sb, "suffix"), do: shared(Enum.reverse(sa), Enum.reverse(sb), "pattern")

  defp shared(sa, sb, _basis) do
    Enum.zip(sa, sb) |> Enum.count(fn {x, y} -> x == y and constant?(x) end)
  end

  # The segments of a path, without an HTTP method before it.
  defp segments(path) do
    path
    |> String.split(" ", parts: 2)
    |> List.last()
    |> String.split(["/", "\\"], trim: true)
  end

  defp constant?(segment), do: not String.contains?(segment, ["{}", "*", "?", "${"])

  defp namespace(a, b) do
    case {contract_namespace(a), contract_namespace(b)} do
      {ns, ns} when ns != nil -> "equal"
      _ -> "none"
    end
  end

  defp contract_namespace(e), do: get_in(e.attributes, ["contract", "namespace"])
end
