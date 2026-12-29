# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.Conditional do
  @moduledoc """
  Which lambdas and method references of a method may not run, although the
  method gives them to code that runs them: `orders.forEach(λ)` runs none for
  an empty list, `given.ifPresent(λ)` none without a value (see
  `SdmapJavaArchive.Later.only_on/2`).

  They surely run if the method shows that there is a value or an element:
  `Optional.of(order).ifPresent(λ)`, `List.of(first).stream().map(…).forEach(λ)`.
  What a loop, a parameter or a function brings (`Optional.of(order).map(…)` may
  be empty), and the elements of an array, are not known. A stream may leave out
  the steps before its end (`count()`), so only what ends it surely runs. A lambda
  that the method also uses in another way counts as run.
  """

  alias SdmapJavaArchive.Later

  # What gives an object that calls the lambda when something else uses it.
  @holding ~r/^java\.util\.Comparator#|^java\.util\.stream\.Collectors#/
  @filled ~r/^java\.util\.((List|Set|Map|Optional|stream\.Stream)#of|Collections#singleton\w*)\((?!\)|\[)/
  # What hands on as many elements, or some if there are any.
  @passes ~w(asDoubleStream asLongStream boxed distinct entrySet keySet map
             mapToDouble mapToInt mapToLong mapToObj parallel parallelStream peek sequential sorted
             stream toList unordered values)
  @ends ~r/^java\.util\.(?!stream\.)|#(forEach|(any|all|none)Match|reduce|collect)/

  @doc "The numbers of the nodes that make such a lambda, of the `nodes` of a control flow."
  @spec lambdas([map()]) :: MapSet.t(non_neg_integer())
  def lambdas(nodes) do
    if Enum.any?(nodes, &(&1["lambda"] == true)), do: read(nodes), else: MapSet.new()
  end

  @doc """
  The keys of the methods that only such lambdas name, or ones that the
  method just keeps (`kept`).
  """
  @spec methods([map()]) :: MapSet.t(String.t())
  def methods(nodes) do
    lambdas = lambdas(nodes)

    {maybe, sure} =
      for({%{"method" => key} = node, i} <- Enum.with_index(nodes), do: {key, node["kept"], i})
      |> Enum.split_with(fn {_key, kept, i} -> kept == true or i in lambdas end)

    MapSet.difference(MapSet.new(maybe, &elem(&1, 0)), MapSet.new(sure, &elem(&1, 0)))
  end

  defp read(nodes) do
    indexed = Enum.with_index(nodes)

    known =
      for {node, i} <- indexed, reduce: MapSet.new() do
        known -> if filled?(node, known), do: MapSet.put(known, i), else: known
      end

    uses = for {node, i} <- indexed, use <- uses(node, i), do: use
    uses = Enum.group_by(uses, &elem(&1, 0), &Tuple.delete_at(&1, 0))

    # What uses a value comes after it.
    sure =
      for {node, i} <- Enum.reverse(indexed), node["kind"] == "call", reduce: %{} do
        sure -> Map.put(sure, i, uses[i] == nil or Enum.any?(uses[i], &runs?(&1, known, sure)))
      end

    for {%{"lambda" => true}, i} <- indexed, sure[i] == false, into: MapSet.new(), do: i
  end

  # The nodes that a node uses, each with the call and the argument that it
  # is there, or `nil` for any other use.
  defp uses(%{"kind" => kind, "method" => key} = node, i)
       when kind in ["call", "create"] and is_binary(key) do
    given =
      for {value, n} <- Enum.with_index(List.wrap(node["from"])), used <- used(value) do
        {used, if(value == %{"node" => used} and node["lambda"] != true, do: {node, i, n})}
      end

    for(used <- used([node["on"], node["value"]]), do: {used, nil}) ++ given
  end

  defp uses(node, _i),
    do: for(used <- used([node["on"], node["value"], node["from"]]), do: {used, nil})

  defp used(values) when is_list(values), do: Enum.flat_map(values, &used/1)
  defp used(%{"node" => i}), do: [i]
  defp used(%{"one_of" => values}), do: used(values)
  defp used(%{"computed" => values}), do: used(values)
  defp used(_value), do: []

  defp runs?({nil}, _known, _sure), do: true

  defp runs?({{%{"method" => key} = node, i, n}}, known, sure) do
    case Later.only_on(key, n) do
      :present -> filled_in?(node["on"], known)
      :absent -> (node["on"] || hd(node["from"])) == %{"constant" => "null"}
      :elements -> key =~ @ends and filled_in?(node["on"], known)
      on when on in [:key, :several, :logged, :error, :rejected] -> false
      _ -> not (key =~ @holding) or Map.get(sure, i, true)
    end
  end

  # Whether a node surely gives a value, or a collection or a stream with elements.
  defp filled?(%{"method" => "java.util." <> _ = key} = node, known) do
    key =~ @filled or
      (name(key) in @passes and not (key =~ "Optional#map(") and filled_in?(node["on"], known))
  end

  defp filled?(_node, _known), do: false

  defp name(key), do: key |> String.split(["#", "("]) |> Enum.at(1)

  defp filled_in?(%{"node" => i}, known), do: MapSet.member?(known, i)
  defp filled_in?(_value, _known), do: false
end
