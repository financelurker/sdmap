# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSimilarity.Matcher do
  @moduledoc """
  Rates how alike two structures (`SdmapSimilarity.Structures`) are, by
  classical schema matching, without training:

  1. **Field pairs.** Each pair of fields gets a score from 0 to 100: the
     similarity of their names (the larger of the weighted token overlap,
     with rare tokens weighing more, and the Jaro-Winkler similarity of
     the joined tokens above 0.7), times a factor from 0.7 to 1 for how
     well their types fit (`SdmapSimilarity.Types.compatible/2`).
  2. **Assignment.** The best one-to-one assignment of fields
     (`SdmapSimilarity.Assignment`); pairs scoring at least #{50} count.
  3. **Structure value.** 80 % the share of fields the counted pairs cover
     on both sides, weighted by their scores, 20 % the token overlap of the
     structure names; as an integer from 0 to 100. Fewer than two counted
     pairs give 0.

  The weights of rare tokens come from all structures of the map
  (`weights/1`), so the same map gives the same values.
  """

  alias SdmapSimilarity.{Assignment, Types}

  @pair_threshold 50

  @typedoc "A rated structure pair: value, field pairs and the signals behind the value."
  @type rating :: %{
          value: 0..100,
          pairs: [{String.t(), String.t(), 0..100}],
          signals: %{fields: 0..100, name: 0..100}
        }

  @doc """
  The weight of each token: rarer tokens among the fields of all
  structures weigh more (inverse document frequency, at least 1).
  """
  @spec weights([SdmapSimilarity.Structures.t()]) :: %{String.t() => float()}
  def weights(structures) do
    n = length(structures)

    structures
    |> Enum.flat_map(fn s -> s.fields |> Enum.flat_map(& &1.tokens) |> Enum.uniq() end)
    |> Enum.frequencies()
    |> Map.new(fn {token, df} -> {token, 1.0 + :math.log((n + 1) / (df + 1))} end)
  end

  @doc "Rates two structures with the token weights of the map."
  @spec rate(SdmapSimilarity.Structures.t(), SdmapSimilarity.Structures.t(), map()) :: rating()
  def rate(a, b, weights) do
    matrix = for fa <- a.fields, do: for(fb <- b.fields, do: field_score(fa, fb, weights))

    pairs =
      for {i, j} <- Assignment.best(matrix),
          score = matrix |> Enum.at(i) |> Enum.at(j),
          score >= @pair_threshold,
          do: {Enum.at(a.fields, i).name, Enum.at(b.fields, j).name, score}

    covered = pairs |> Enum.map(&elem(&1, 2)) |> Enum.sum()
    total = length(a.fields) + length(b.fields)
    fields = if total == 0, do: 0.0, else: 2 * covered / (100 * total)
    name = jaccard(a.tokens, b.tokens, %{})
    value = if length(pairs) < 2, do: 0, else: round(100 * (0.8 * fields + 0.2 * name))

    %{
      value: min(value, 100),
      pairs: Enum.sort(pairs),
      signals: %{fields: round(100 * fields), name: round(100 * name)}
    }
  end

  @doc """
  The score of two fields, from 0 to 100.

      iex> f = fn name, kind -> %{name: name, tokens: SdmapSimilarity.Names.tokens(name), kind: kind} end
      iex> SdmapSimilarity.Matcher.field_score(f.("customerNr", :text), f.("customer_number", :text), %{})
      100
      iex> SdmapSimilarity.Matcher.field_score(f.("created", :time), f.("status", :text), %{})
      0
  """
  @spec field_score(map(), map(), map()) :: 0..100
  def field_score(a, b, weights) do
    names = max(jaccard(a.tokens, b.tokens, weights), jaro(a.tokens, b.tokens))
    types = Types.compatible(a.kind, b.kind)
    round(100 * names * (0.7 + 0.3 * types / 100))
  end

  # The weighted overlap of two token sets, from 0 to 1.
  defp jaccard(a, b, weights) do
    a = MapSet.new(a)
    b = MapSet.new(b)
    weight = fn set -> set |> Enum.map(&Map.get(weights, &1, 1.0)) |> Enum.sum() end
    union = weight.(MapSet.union(a, b))
    if union == 0, do: 0.0, else: weight.(MapSet.intersection(a, b)) / union
  end

  # The Jaro-Winkler similarity of the joined tokens, scaled so that 0.7
  # and below give 0 and 1 gives 1.
  defp jaro(a, b) do
    jw = jaro_winkler(Enum.join(a), Enum.join(b))
    max(0.0, (jw - 0.7) / 0.3)
  end

  @doc """
  The Jaro-Winkler similarity of two strings, from 0 to 1 (prefix scale
  0.1, at most four characters).

      iex> SdmapSimilarity.Matcher.jaro_winkler("martha", "marhta") |> Float.round(3)
      0.961
  """
  @spec jaro_winkler(String.t(), String.t()) :: float()
  def jaro_winkler(a, b) do
    a = String.graphemes(a)
    b = String.graphemes(b)
    j = jaro_similarity(a, b)

    prefix =
      a |> Enum.zip(b) |> Enum.take(4) |> Enum.take_while(fn {x, y} -> x == y end) |> length()

    j + prefix * 0.1 * (1 - j)
  end

  # The first unused position of ch in b within the window around i.
  defp match_in_window(ch, i, window, bt, used) do
    lo = max(0, i - window)
    hi = min(tuple_size(bt) - 1, i + window)

    if lo <= hi,
      do: Enum.find(lo..hi//1, &(not Map.has_key?(used, &1) and elem(bt, &1) == ch))
  end

  defp jaro_similarity([], []), do: 1.0
  defp jaro_similarity([], _), do: 0.0
  defp jaro_similarity(_, []), do: 0.0

  defp jaro_similarity(a, b) do
    la = length(a)
    lb = length(b)
    window = max(div(max(la, lb), 2) - 1, 0)
    bt = List.to_tuple(b)

    {matches_a, used_b} =
      a
      |> Enum.with_index()
      |> Enum.reduce({[], %{}}, fn {ch, i}, {acc, used} ->
        case match_in_window(ch, i, window, bt, used) do
          nil -> {acc, used}
          k -> {[ch | acc], Map.put(used, k, true)}
        end
      end)

    m = length(matches_a)

    if m == 0 do
      0.0
    else
      matches_b = used_b |> Map.keys() |> Enum.sort() |> Enum.map(&elem(bt, &1))

      t =
        matches_a |> Enum.reverse() |> Enum.zip(matches_b) |> Enum.count(fn {x, y} -> x != y end)

      (m / la + m / lb + (m - t / 2) / m) / 3
    end
  end
end
