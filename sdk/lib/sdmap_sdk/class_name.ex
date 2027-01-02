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
  @qualified ~r/([\p{L}_$][\p{L}\p{N}_$]*(?:\.[\p{L}_$][\p{L}\p{N}_$]*)*)(\(?)/u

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
  arguments and array brackets stay. A type with parentheses, as Elixir
  writes it, keeps the last name before it, since many modules name their
  type `t()`.

      iex> SdmapSdk.ClassName.short("java.util.Map$Entry[]")
      "Map.Entry[]"
      iex> SdmapSdk.ClassName.short("java.util.Map<java.lang.String, ? extends com.x.Order$>")
      "Map<String, ? extends Order$>"
      iex> SdmapSdk.ClassName.short("{:ok, Shop.Sales.Order.t()} | :error")
      "{:ok, Order.t()} | :error"
  """
  @spec short(String.t()) :: String.t()
  def short(type) do
    if ascii?(type),
      do: type |> simple(<<>>) |> dotted(),
      else: @qualified |> Regex.replace(type, &last/3) |> dotted()
  end

  defp last(_all, name, parenthesis) do
    kept = if parenthesis == "", do: 1, else: 2
    (name |> String.split(".") |> Enum.take(-kept) |> Enum.join(".")) <> parenthesis
  end

  defguardp starts(c) when c in ?a..?z or c in ?A..?Z or c in [?_, ?$]

  defp ascii?(<<c, rest::binary>>) when c < 128, do: ascii?(rest)
  defp ascii?(rest), do: rest == ""

  # The text with only the last of the identifiers joined by dots, or the
  # last two before a parenthesis.
  defp simple(<<c, _::binary>> = text, done) when starts(c), do: simple(text, text, 0, 0, done)
  defp simple(<<c, rest::binary>>, done), do: simple(rest, <<done::binary, c>>)
  defp simple(<<>>, done), do: done

  # In an identifier, of which `size` bytes are read, after one of `before`
  # bytes (with its dot), both at the beginning of `name`.
  defp simple(<<c, rest::binary>>, name, before, size, done) when starts(c) or c in ?0..?9,
    do: simple(rest, name, before, size + 1, done)

  defp simple(<<?., c, _::binary>> = text, name, before, size, done) when starts(c) do
    <<?., next::binary>> = text
    simple(next, binary_part(name, before, byte_size(name) - before), size + 1, 0, done)
  end

  defp simple(<<?(, _::binary>> = rest, name, before, size, done),
    do: simple(rest, <<done::binary, binary_part(name, 0, before + size)::binary>>)

  defp simple(rest, name, before, size, done),
    do: simple(rest, <<done::binary, binary_part(name, before, size)::binary>>)
end
