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
  """
  @spec label(SdmapSdk.Element.t()) :: String.t()
  def label(%{type: "function", name: name, key: key, attributes: a}) when is_map(a) do
    case String.split(name, "(", parts: 2) do
      [simple, _] -> simple <> "(" <> parameters(a) <> ")" <> result(key, a)
      [_] -> name
    end
  end

  def label(%{name: name}), do: name

  defp parameters(a) do
    erased = list(a["parameters"])
    types = a["generic_parameters"] |> list() |> same_length(erased)
    names = a["parameter_names"] |> list() |> same_length(erased)

    erased
    |> Enum.with_index()
    |> Enum.map_join(", ", fn {type, i} ->
      type = Build.simple_type(Enum.at(types, i) || type)

      case Enum.at(names, i) do
        name when is_binary(name) and name != "" -> name <> ": " <> type
        _ -> type
      end
    end)
  end

  defp result(key, a) do
    returns = a["returns"]

    cond do
      String.contains?(key, "#<init>(") -> ""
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
