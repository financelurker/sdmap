# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only
defmodule SdmapUml.Signature do
  @moduledoc """
  The label of a method as a reader sees it in the code: its name, its
  parameters with names and types, and its result, such as
  `findById(id: long): Optional<Owner>`.

  Types are simple names (see `SdmapUml.Build.simple_type/1`), with type
  arguments where the class file records them (`generic_parameters`,
  `generic_returns`). Parameter names come from `parameter_names`; without
  them a parameter shows only its type. Constructors, `void` methods and
  static initializers show no result.

  A function that is known by its arity, as in Erlang and Elixir, has its
  parameters instead of the arity if its source code is known:
  `place(order: Order.t(), opts)` for `place/2`.
  """

  alias SdmapUml.Build

  @doc """
  The label of an element: for a method its signature, for any other
  element its name.

      iex> method = %SdmapSdk.Element{id: "m", type: "function", key: "a.B#find(J)Ljava/util/Optional;",
      ...>   name: "find(long)", source: "s", attributes: %{
      ...>     "parameters" => ["long"], "parameter_names" => ["id"],
      ...>     "returns" => "java.util.Optional",
      ...>     "generic_returns" => "java.util.Optional<a.Owner>"}}
      iex> SdmapUml.Signature.label(method)
      "find(id: long): Optional<Owner>"
      iex> place = %{method | name: "place/2", attributes: %{"name" => "place", "arity" => 2,
      ...>     "parameter_names" => ["order", "opts"]}}
      iex> SdmapUml.Signature.label(place)
      "place(order, opts)"
  """
  @spec label(SdmapSdk.Element.t()) :: String.t()
  def label(%{type: "function", name: name, attributes: a} = element) when is_map(a) do
    if by_arity?(a) or String.contains?(name, "("),
      do: name(element) <> "(" <> Enum.join(parameters(a), ", ") <> ")" <> result(a),
      else: name
  end

  def label(%{name: name}), do: name

  @doc "The name of a function in its label, without its parameters."
  @spec name(SdmapSdk.Element.t()) :: String.t()
  def name(%{name: name, attributes: a}) do
    if by_arity?(a), do: a["name"], else: name |> String.split("(", parts: 2) |> hd()
  end

  @doc """
  Whether a function that is known by its arity has parameters to show
  instead, from its attributes.
  """
  @spec by_arity?(map()) :: boolean()
  def by_arity?(%{"arity" => _, "name" => _, "parameter_names" => names}), do: is_list(names)
  def by_arity?(_attributes), do: false

  @doc "The parameters of a function as its label shows them, from its attributes."
  @spec parameters(map()) :: [String.t()]
  def parameters(a) do
    for {name, type} <- typed(a) do
      type = Build.simple_type(type)
      if name not in [nil, "_"] and type != nil, do: name <> ": " <> type, else: type || name
    end
  end

  @doc """
  The names and the types of a function's parameters, each `nil` if it is not
  known; a type with its type arguments if they are known.
  """
  @spec typed(map()) :: [{String.t() | nil, String.t() | nil}]
  def typed(a) do
    names = list(a["parameter_names"])

    erased =
      if is_list(a["parameters"]),
        do: list(a["parameters"]),
        else: Enum.map(names, fn _ -> nil end)

    generic = a["generic_parameters"] |> list() |> same_length(erased)
    names = same_length(names, erased)

    Enum.with_index(erased, fn type, i ->
      name = Enum.at(names, i)
      {if(name != "", do: name), Enum.at(generic, i) || type}
    end)
  end

  defp result(a) do
    returns = a["returns"]

    cond do
      a["kind"] == "constructor" -> ""
      returns in [nil, "void", "?"] or not is_binary(returns) -> ""
      true -> ": " <> Build.simple_type(string(a["generic_returns"]) || returns)
    end
  end

  defp list(value) when is_list(value), do: Enum.map(value, &string/1)
  defp list(_value), do: []

  defp string(value) when is_binary(value), do: value
  defp string(_value), do: nil

  defp same_length(list, erased) when length(list) == length(erased), do: list
  defp same_length(_list, _erased), do: []
end
