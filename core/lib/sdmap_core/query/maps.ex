# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCore.Query.Maps do
  @moduledoc """
  A question about an element, asked of several maps: which map answers it.

  Each map answers on its own, as `SdmapCore.Query` does for one map; this
  module only decides from their outcomes, so that every client (the CLI,
  a server, a web app) decides alike. The maps come sorted by name.

    * exactly one map answers: that one, and only that one
    * several answer: the reference is ambiguous across maps; none is
      chosen in silence (`{:several, names}`)
    * none answers, but one map knows the first element of a question
      about two (`path`), another map the second and no map both: the two lie in
      different maps (`{:different_maps, from_map, to_map}`); a question
      does not cross maps yet
    * none answers otherwise: the first reason other than `:not_found` in
      the order of the maps, such as an ambiguous reference within one map,
      with its map; else `:not_found`

  A map that cannot answer at all, such as one that is not built, is
  `:skipped` and counts as not knowing the element. One pass over the
  outcomes: linear in the number of maps.
  """

  @typedoc """
  How one map answered: with its answer, with the reason it has none (and,
  for a question about two elements, which of them it knows), or not at
  all.
  """
  @type outcome(answer) ::
          {:ok, answer}
          | {:error, term()}
          | {:error, term(), known :: [boolean()]}
          | :skipped

  @typedoc "Which map answers, or why none does."
  @type pick(answer) ::
          {:ok, String.t(), answer}
          | {:error, {:several, [String.t()]}}
          | {:error, {:different_maps, String.t(), String.t()}}
          | {:error, {String.t(), term()}}
          | {:error, :not_found}

  @doc "Decides which of the maps, given with their outcomes, answers."
  @spec pick([{String.t(), outcome(answer)}]) :: pick(answer) when answer: term()
  def pick(outcomes) do
    case for({name, {:ok, answer}} <- outcomes, do: {name, answer}) do
      [{name, answer}] -> {:ok, name, answer}
      [_, _ | _] = several -> {:error, {:several, Enum.map(several, &elem(&1, 0))}}
      [] -> none(outcomes)
    end
  end

  defp none(outcomes) do
    with nil <- apart(outcomes),
         nil <- Enum.find_value(outcomes, &reason/1) do
      {:error, :not_found}
    end
  end

  # The first map that knows the first element and another that knows the
  # second, unless one map knows both: then that map's reason stands.
  defp apart(outcomes) do
    from = Enum.find_value(outcomes, &knows(&1, 0))
    to = Enum.find_value(outcomes, &knows(&1, 1))
    both = Enum.any?(outcomes, &match?({_name, {:error, _reason, [true, true]}}, &1))
    if from && to && from != to && not both, do: {:error, {:different_maps, from, to}}
  end

  defp knows({name, {:error, _reason, known}}, i), do: if(Enum.at(known, i), do: name)
  defp knows(_outcome, _i), do: nil

  defp reason({_name, {:error, {:not_found, _}, _}}), do: nil
  defp reason({_name, {:error, {:not_found, _}}}), do: nil
  defp reason({name, {:error, reason, _known}}), do: {:error, {name, reason}}
  defp reason({name, {:error, reason}}), do: {:error, {name, reason}}
  defp reason(_outcome), do: nil
end
