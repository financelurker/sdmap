# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmapTest.DeadStep do
  @moduledoc """
  Puts a node that never runs in front of the others of a control flow, so
  that a reader that counts only the nodes that run names a wrong one.
  Test files load it with `Code.require_file/2`.
  """

  @doc "The elements, with such a node as number 1 of each `control_flow`."
  def insert(elements), do: Enum.map(elements, &element/1)

  defp element(%{attributes: %{"control_flow" => %{"edges" => [_ | _]} = flow}} = e) do
    flow = moved(flow)
    nodes = List.insert_at(flow["nodes"], 1, %{"kind" => "call", "method" => "x.Dead#step()V"})
    put_in(e.attributes["control_flow"], %{flow | "nodes" => nodes})
  end

  defp element(element), do: element

  # Each number of a node, in edges, regions, values and the nodes themselves.
  defp moved(%{} = map), do: Map.new(map, fn {key, value} -> {key, moved(key, value)} end)
  defp moved(list) when is_list(list), do: Enum.map(list, &moved/1)
  defp moved(value), do: value

  defp moved(key, i) when key in ~w(from to handler node runs) and is_integer(i), do: number(i)

  defp moved("nodes", [i | _] = numbers) when is_integer(i), do: Enum.map(numbers, &number/1)
  defp moved(_key, value), do: moved(value)

  defp number(i), do: if(i == 0, do: 0, else: i + 1)
end
