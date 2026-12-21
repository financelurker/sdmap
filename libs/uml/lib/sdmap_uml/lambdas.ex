# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapUml.Lambdas do
  @moduledoc """
  Which call gets each lambda and method reference of a control flow.

  In the bytecode, a lambda or method reference (a `call` node with
  `lambda: true`) is made right before the call it is passed to:
  `retry(() -> quote(sku))` is the lambda, then `retry`. Before a method
  reference on an object (`repo::save`), javac reads the object and checks
  it for null (`Objects.requireNonNull`). So the call that gets a lambda
  is the first call after it on a straight path, past reads of fields,
  those null checks and further lambdas for the same call
  (`ifPresentOrElse(repo::save, () -> …)`), if that call takes an object.

  Outputs show a lambda at the call that gets it, not before it.
  """

  @null_check "java.util.Objects#requireNonNull("

  @doc """
  For each lambda node of a control flow (`nodes` and `edges` as in the
  specification), the index of the call node that gets it, where a
  straight path leads there.
  """
  @spec receivers(map()) :: %{non_neg_integer() => non_neg_integer()}
  def receivers(%{"nodes" => nodes, "edges" => edges}) when is_list(nodes) and is_list(edges) do
    nodes = List.to_tuple(nodes)
    succ = Enum.group_by(edges, & &1["from"], & &1["to"])
    pred = Enum.group_by(edges, & &1["to"], & &1["from"])

    for i <- 0..(tuple_size(nodes) - 1)//1,
        lambda?(elem(nodes, i)),
        j = receiver(i, nodes, succ, pred, tuple_size(nodes)),
        j != nil,
        into: %{},
        do: {i, j}
  end

  def receivers(_flow), do: %{}

  defp receiver(_i, _nodes, _succ, _pred, 0), do: nil

  defp receiver(i, nodes, succ, pred, steps) do
    with [j] <- Enum.uniq(Map.get(succ, i, [])),
         [^i] <- Enum.uniq(Map.get(pred, j, [])) do
      node = elem(nodes, j)

      cond do
        passed?(node) -> receiver(j, nodes, succ, pred, steps - 1)
        takes_object?(node) -> j
        true -> nil
      end
    else
      _ -> nil
    end
  end

  # What may stand between a lambda and the call that gets it.
  defp passed?(%{"kind" => "read"}), do: true
  defp passed?(%{"kind" => "call", "lambda" => true}), do: true
  defp passed?(%{"kind" => "call", "method" => @null_check <> _}), do: true
  defp passed?(_node), do: false

  # A call that may take a lambda: one with a parameter of a class type.
  defp takes_object?(%{"kind" => "call", "method" => m}) when is_binary(m) do
    case String.split(m, "(", parts: 2) do
      [_, params] -> params |> String.split(")", parts: 2) |> hd() |> String.contains?(["L", "["])
      _ -> false
    end
  end

  defp takes_object?(_node), do: false

  defp lambda?(%{"kind" => "call", "lambda" => true, "method" => m}) when is_binary(m), do: true
  defp lambda?(_node), do: false
end
