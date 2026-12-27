# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmapSdk.ClassName do
  @moduledoc """
  Qualified names of classes as they are shown: without package, nested
  classes joined by dots.

  Compiled code joins a nested class to the class around it with `$`. A
  `$` at the beginning or the end belongs to the name instead: Scala
  compiles `object Order` to the class `Order$`, next to the class `Order`.
  """

  # Identifiers joined by dots.
  @qualified ~r/[\p{L}_$][\p{L}\p{N}_$]*(?:\.[\p{L}_$][\p{L}\p{N}_$]*)*/u

  @doc """
  The name with a dot between nested classes. Its package stays.

      iex> SdmapSdk.ClassName.dotted("java.util.Map$Entry")
      "java.util.Map.Entry"
      iex> SdmapSdk.ClassName.dotted("Order$Line$")
      "Order.Line$"
      iex> SdmapSdk.ClassName.dotted("Order$$anon$1")
      "Order.anon.1"
  """
  @spec dotted(String.t()) :: String.t()
  def dotted(name), do: Regex.replace(~r/(?<=[\p{L}\p{N}_>])\$+(?=[\p{L}\p{N}_])/u, name, ".")

  @doc """
  The type with each name in it without its package, as `dotted/1`. Type
  arguments and array brackets stay.

      iex> SdmapSdk.ClassName.short("java.util.Map$Entry[]")
      "Map.Entry[]"
      iex> SdmapSdk.ClassName.short("java.util.Map<java.lang.String, ? extends com.x.Order$>")
      "Map<String, ? extends Order$>"
  """
  @spec short(String.t()) :: String.t()
  def short(type) do
    @qualified
    |> Regex.replace(type, &(&1 |> String.split(".") |> List.last()))
    |> dotted()
  end
end
