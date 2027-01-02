# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmapSdk.ClassName do
  @moduledoc """
  Qualified names of classes as they are shown: without package, nested
  classes joined by dots.

  Compiled code joins a nested class to the class around it with `$`. A
  `$` at the beginning or the end belongs to the name instead: Scala
  compiles `object Order` to the class `Order$`, next to the class `Order`.

  A language without packages names a unit by the file or the library that
  holds it: `src/app/owner.ts::Owner`, `npm/rxjs::Observable`. What is before the
  `::` is left out in the same way, if it has a `/` or a `.`: `<<_::8>>` and
  `name::atom()` of Elixir and Erlang name no unit.
  """

  # What is before a `::`, in a type with other names around it.
  @home ~r/[^\s<>,;|&(){}\[\]"'`]*[\/.][^\s<>,;|&(){}\[\]"'`]*::/u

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
      iex> SdmapSdk.ClassName.short("npm/rxjs::Observable<src/app/owner.ts::Owner[]>")
      "Observable<Owner[]>"
      iex> SdmapSdk.ClassName.short("<<_::8, _::_*8>> | name::atom()")
      "<<_::8, _::_*8>> | name::atom()"
  """
  @spec short(String.t()) :: String.t()
  def short(type) do
    type = without_home(type)

    if ascii?(type),
      do: type |> simple(<<>>) |> dotted(),
      else: @qualified |> Regex.replace(type, &last/3) |> dotted()
  end

  defp last(_all, name, parenthesis) do
    kept = if parenthesis == "", do: 1, else: 2
    (name |> String.split(".") |> Enum.take(-kept) |> Enum.join(".")) <> parenthesis
  end

  defp without_home(type) do
    if :binary.match(type, "::") == :nomatch, do: type, else: Regex.replace(@home, type, "")
  end

  @doc """
  The last part of the qualified name of one class, as compiled.

      iex> SdmapSdk.ClassName.last("java.util.Map$Entry")
      "Map$Entry"
      iex> SdmapSdk.ClassName.last("src/app/owner.ts::Owner")
      "Owner"
  """
  @spec last(String.t()) :: String.t()
  def last(name), do: name |> without_home() |> String.split(".") |> List.last()

  @doc """
  The name of a class within its `package`, as `dotted/1`. A file is called by
  its name in its folder.

      iex> SdmapSdk.ClassName.within("shop.Order$Line", "shop")
      "Order.Line"
      iex> SdmapSdk.ClassName.within("src/app/owner.ts::Owner", "src/app")
      "Owner"
      iex> SdmapSdk.ClassName.within("src/app/owner.ts", "src/app")
      "owner.ts"
  """
  @spec within(String.t(), String.t()) :: String.t()
  def within(key, package) do
    key
    |> without_home()
    |> String.replace_prefix(package <> ".", "")
    |> String.replace_prefix(package <> "/", "")
    |> dotted()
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
