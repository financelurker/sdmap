# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaFlow.Generics do
  @moduledoc """
  The type arguments that a class gives the types above it, and whether a
  type argument fits another one.

      class OrderPlaced extends Placed<Order> {}

  `above/2` tells for `OrderPlaced` that it gives `Placed` the argument
  `Order`, and `fits/2` that this fits `Placed<Order>` and `Placed<?>`, but
  never `Placed<Invoice>`.
  """

  alias SdmapJavaArchive.Jdk
  alias SdmapJavaFlow.Classes

  @typedoc """
  A type argument that is given: the type as written, and its class with
  those above it as far as they are known. `nil` for one that is left open, such as
  the `T` of an object of `new Placed<>(order)`: Java forgets it.
  """
  @type given :: {String.t(), [String.t()]} | nil

  @typedoc "Whether something holds."
  @type holds :: :sure | :possible | :never

  @object "java.lang.Object"
  @roots [@object, "java.lang.Record", "java.lang.Enum"]

  @doc "What stands for a forgotten type argument: any object."
  @spec object() :: given()
  def object, do: {@object, [@object]}

  @doc """
  The type arguments that objects of `type`, a class with or without its own
  (`Placed<Order>`), give it and each type with type arguments above it.
  """
  @spec above(Classes.t(), String.t()) :: %{String.t() => [given()]}
  def above(java, type) do
    java
    |> above(type, %{}, %{})
    |> Map.new(fn {raw, arguments} -> {raw, Enum.map(arguments, &given(java, &1))} end)
  end

  defp above(java, type, bound, found) do
    {raw, arguments} = Classes.type_arguments(type)
    arguments = Enum.map(arguments, &if(variable?(&1), do: bound[&1], else: &1))
    class = java.types[raw]

    cond do
      is_map_key(found, raw) or (class == nil and arguments == []) ->
        found

      class == nil ->
        Map.put(found, raw, arguments)

      true ->
        parameters = class.attributes["type_parameters"] || []
        bound = parameters |> Enum.zip(arguments) |> Map.new()
        found = Map.put(found, raw, Enum.map(parameters, &bound[&1]))
        Enum.reduce(supers(class.attributes), found, &above(java, &1, bound, &2))
    end
  end

  defp supers(attributes) do
    List.wrap(attributes["generic_super"] || attributes["super"]) ++
      (attributes["generic_interfaces"] || attributes["interfaces"] || [])
  end

  defp given(_java, nil), do: nil

  defp given(java, type) do
    {raw, _arguments} = Classes.type_arguments(type)

    supers =
      for known <- List.wrap(java.types[raw]),
          class <- Classes.hierarchy(java, known),
          name <- [class.attributes["super"] | class.attributes["interfaces"] || []],
          do: name

    names = Enum.uniq([raw | supers])
    platform = for name <- names, %{supertypes: above} <- [Jdk.type(name)], do: above
    {type, Enum.uniq(names ++ Enum.concat(platform))}
  end

  @doc """
  Whether the type argument `given` fits the one that is `wanted`, as written.
  Type arguments are the same or do not fit: `Placed<Item>` is no `Placed<Order>`,
  even if `Order` extends `Item`. Wildcards take what is within their bound.
  """
  @spec fits(String.t(), given()) :: holds()
  def fits("?", _given), do: :sure
  def fits("? extends " <> @object, _given), do: :sure
  def fits(_wanted, nil), do: :possible

  def fits("? extends " <> bound, {_type, above}) do
    {raw, arguments} = Classes.type_arguments(bound)

    cond do
      raw in above -> if arguments == [], do: :sure, else: :possible
      Enum.any?(above, &(&1 in @roots)) -> :never
      true -> :possible
    end
  end

  def fits("? super " <> bound, {type, _above}),
    do: if(type == bound, do: :sure, else: :possible)

  def fits(wanted, {type, _above}) do
    {raw, arguments} = Classes.type_arguments(wanted)
    {given_raw, given} = Classes.type_arguments(type)

    cond do
      variable?(wanted) -> :sure
      raw != given_raw -> :never
      true -> all_fit(arguments, Enum.map(given, &told/1))
    end
  end

  defp told(type), do: if(not variable?(type), do: {type, [type]})

  @doc "Whether all of the type arguments `given` fit those that are `wanted`."
  @spec all_fit([String.t()], [given()]) :: holds()
  def all_fit(wanted, given) do
    holds = for {w, i} <- Enum.with_index(wanted), do: fits(w, Enum.at(given, i))
    Enum.find([:never, :possible], :sure, &(&1 in holds))
  end

  @doc "Whether a type argument as written is a type variable, such as `T`."
  @spec variable?(String.t()) :: boolean()
  def variable?(type), do: not String.contains?(type, ".") and not String.starts_with?(type, "?")
end
