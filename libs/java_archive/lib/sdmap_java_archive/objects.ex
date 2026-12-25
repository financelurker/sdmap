# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.Objects do
  @moduledoc """
  The objects in a collection or an `Optional` that a method makes and
  nothing changes later: the attribute `objects` of the specification.

  For `for (Port port : List.of(new PortA(), new PortB()))`, the calls of
  `List.of`, `List.iterator()` and `Iterator.next()` name the two objects.
  """

  @made ~r/^java\.util\.(List#of|Set#of|Optional#(of|ofNullable))\(/
  @taken ~r/^java\.util\.(List#(get|getFirst|getLast)|Iterator#next|Optional#(get|orElseThrow))\(/
  # More steps from a call back to the collection are not followed.
  @max_steps 8

  @doc """
  Adds `"objects"` to the `call` nodes of the methods of one class, given
  with their control flows (`SdmapJavaArchive.ControlFlow`) or `nil`.
  """
  @spec mark([method], String.t()) :: [method]
        when method: %{
               :name => String.t(),
               :descriptor => String.t(),
               :control_flow => map() | nil,
               optional(atom()) => term()
             }
  def mark(methods, class) do
    if Enum.any?(methods, &made?/1) do
      flows = Map.new(methods, &{class <> "#" <> &1.name <> &1.descriptor, &1.control_flow})
      Enum.map(methods, &if(made?(&1), do: marked(&1, flows), else: &1))
    else
      methods
    end
  end

  defp made?(%{control_flow: %{"nodes" => nodes}}),
    do: Enum.any?(nodes, &(&1["kind"] == "call" and &1["method"] =~ @made))

  defp made?(_method), do: false

  defp marked(%{control_flow: %{"nodes" => nodes} = flow} = method, flows) do
    at = List.to_tuple(nodes)

    %{method | control_flow: %{flow | "nodes" => Enum.map(nodes, &with_objects(&1, at, flows))}}
  end

  defp with_objects(n, at, flows) do
    taken? = n["kind"] == "call" and n["method"] =~ @taken

    with [_ | _] = objects <- held(if(taken?, do: n["on"], else: n), at, flows, @max_steps),
         true <- Enum.all?(objects, &object?/1) do
      Map.put(n, "objects", objects |> Enum.uniq() |> Enum.sort())
    else
      _ -> n
    end
  end

  # Unknown and computed values and constants say nothing about the object.
  defp object?(value),
    do: value != nil and not is_map_key(value, "constant") and not is_map_key(value, "computed")

  # What the collection, its iterator or the `Optional` holds that a value
  # or a call names.
  defp held(%{"node" => i}, at, flows, steps) when steps > 0 and i < tuple_size(at),
    do: held(elem(at, i), at, flows, steps - 1)

  defp held(%{"kind" => "call", "method" => "java.util." <> name = key} = call, at, flows, steps) do
    cond do
      key =~ @made ->
        given(call)

      String.starts_with?(name, ["List#iterator(", "Set#iterator("]) ->
        held(call["on"], at, flows, steps)

      cast?(call, at, flows) ->
        held(call["on"], at, flows, steps)

      true ->
        []
    end
  end

  defp held(_value, _at, _flows, _steps), do: []

  # The arguments of a call, those of an array that it fills one by one; an
  # array from elsewhere may change.
  defp given(%{"method" => key} = call) do
    case {key =~ "([", call["from"]} do
      {true, [%{"computed" => values}]} -> values
      {false, [_ | _] = values} -> values
      _ -> []
    end
  end

  # `map(x -> (Port) x)`: the lambda returns what it gets.
  defp cast?(%{"method" => "java.util.Optional#map(" <> _, "from" => [%{"node" => i}]}, at, flows)
       when i < tuple_size(at) do
    with %{"lambda" => true, "method" => key} = lambda when not is_map_key(lambda, "from") <-
           elem(at, i),
         %{"nodes" => nodes, "truncated" => false} <- flows[key],
         [_ | _] = values <- for(%{"kind" => "return"} = n <- nodes, do: n["value"]) do
      Enum.all?(values, &(&1 == %{"parameter" => 0}))
    else
      _ -> false
    end
  end

  defp cast?(_call, _at, _flows), do: false
end
