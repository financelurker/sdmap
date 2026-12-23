# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmapSdk.Steps do
  @moduledoc """
  The attribute `steps` of a `function`: which nodes of its control flow
  are one step (see the specification's "Steps of a control flow").

  Each analyzer marks the steps of its own technology, so an enrichment
  may add to it (`SdmapSdk.Enrichment`).
  """

  @doc """
  Adds the steps `new` to those a function has: `{joined, left_out}`. A
  step that shares only some of its nodes with one that is there is left
  out. The joined steps are sorted by their nodes; of steps with the same
  nodes, the one added later comes later.

      iex> java = %{"layer" => "java", "kind" => "mechanics", "nodes" => [2]}
      iex> protobuf = %{"layer" => "protobuf", "kind" => "creation", "nodes" => [1, 2, 3], "parts" => []}
      iex> SdmapSdk.Steps.join([java], [protobuf])
      {[protobuf, java], []}
      iex> crossing = %{"layer" => "other", "kind" => "mechanics", "nodes" => [3, 4]}
      iex> SdmapSdk.Steps.join([protobuf, java], [crossing])
      {[protobuf, java], [crossing]}
  """
  @spec join([map()], [map()]) :: {joined :: [map()], left_out :: [map()]}
  def join(old, new) do
    {joined, left_out} =
      Enum.reduce(new, {old, []}, fn step, {steps, left_out} ->
        if Enum.any?(steps, &crossing?(&1["nodes"], step["nodes"])),
          do: {steps, [step | left_out]},
          else: {steps ++ [step], left_out}
      end)

    {joined |> Enum.uniq() |> Enum.sort_by(& &1["nodes"]), Enum.reverse(left_out)}
  end

  defp crossing?(a, b) do
    shared = length(a) - length(a -- b)
    shared not in [0, length(a), length(b)]
  end
end
