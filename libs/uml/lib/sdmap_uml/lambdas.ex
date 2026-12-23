# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapUml.Lambdas do
  @moduledoc """
  Which call gets each lambda and function reference of a control flow.

  A lambda or reference is a `call` node with `lambda: true` that stands
  where the code makes it. The data flow (the `from` of the other calls,
  see the specification) names the calls that get it, in any language.

  Outputs show a lambda at the call that gets it, not before it.
  """

  @doc """
  For each lambda node among the `nodes` of a control flow, the number of
  the call that gets it, if the data flow names exactly one.

      iex> SdmapUml.Lambdas.receivers([
      ...>   %{"kind" => "call", "method" => "A#-run/1-fun-0-/1", "lambda" => true},
      ...>   %{"kind" => "call", "method" => "Enum#map/2", "from" => [%{"parameter" => 0}, %{"node" => 0}]}
      ...> ])
      %{0 => 1}
  """
  @spec receivers([map()]) :: %{non_neg_integer() => non_neg_integer()}
  def receivers(nodes) do
    lambdas = for {%{"kind" => "call", "lambda" => true}, i} <- Enum.with_index(nodes), do: i

    if lambdas == [], do: %{}, else: receivers(MapSet.new(lambdas), nodes)
  end

  defp receivers(lambdas, nodes) do
    for {%{"kind" => "call", "from" => from} = n, j} <- Enum.with_index(nodes),
        n["lambda"] != true,
        i <- from |> Enum.flat_map(&given/1) |> Enum.uniq(),
        i < j and MapSet.member?(lambdas, i) do
      {i, j}
    end
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Enum.flat_map(fn
      {i, [j]} -> [{i, j}]
      _ -> []
    end)
    |> Map.new()
  end

  # The nodes a value may be the result of, alone or in a list.
  defp given(%{"node" => i}), do: [i]
  defp given(%{"one_of" => values}), do: Enum.flat_map(values, &given/1)
  defp given(%{"computed" => values}), do: Enum.flat_map(values, &given/1)
  defp given(_value), do: []
end
