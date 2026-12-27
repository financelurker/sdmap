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

  # Identifiers joined by dots. Outputs shorten many names, so that names in
  # ASCII, nearly all, are read in one pass over their bytes instead.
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
  def dotted(name) do
    if :binary.match(name, "$") == :nomatch,
      do: name,
      else: Regex.replace(~r/(?<=[\p{L}\p{N}_>])\$+(?=[\p{L}\p{N}_])/u, name, ".")
  end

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
    if ascii?(type),
      do: type |> simple(<<>>) |> dotted(),
      else:
        @qualified |> Regex.replace(type, &(&1 |> String.split(".") |> List.last())) |> dotted()
  end

  defguardp starts(c) when c in ?a..?z or c in ?A..?Z or c in [?_, ?$]

  defp ascii?(<<c, rest::binary>>) when c < 128, do: ascii?(rest)
  defp ascii?(rest), do: rest == ""

  # The text with only the last of the identifiers joined by dots.
  defp simple(<<c, _::binary>> = text, done) when starts(c), do: simple(text, text, 0, done)
  defp simple(<<c, rest::binary>>, done), do: simple(rest, <<done::binary, c>>)
  defp simple(<<>>, done), do: done

  # In an identifier, of which `size` bytes are read.
  defp simple(<<c, rest::binary>>, name, size, done) when starts(c) or c in ?0..?9,
    do: simple(rest, name, size + 1, done)

  defp simple(<<?., c, _::binary>> = text, _name, _size, done) when starts(c) do
    <<?., next::binary>> = text
    simple(next, next, 0, done)
  end

  defp simple(rest, name, size, done),
    do: simple(rest, <<done::binary, binary_part(name, 0, size)::binary>>)
end
