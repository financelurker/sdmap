# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.Properties do
  @moduledoc """
  Reads the `key=value` files found in JARs: `pom.properties`, the keys of
  configuration files such as `application.properties`, and the main
  section of `META-INF/MANIFEST.MF` (`Key: value`, with continuation lines
  that start with a space).
  """

  @doc """
  Parses a `.properties` file of plain `key=value` lines. Comments (`#`, `!`)
  and blank lines are skipped; escapes and continuation lines are not
  interpreted, which is enough for `pom.properties`.
  """
  @spec parse_properties(binary()) :: %{String.t() => String.t()}
  def parse_properties(content) do
    for line <- lines(content),
        line = String.trim(line),
        line != "",
        not String.starts_with?(line, ["#", "!"]),
        [key, value] <- [String.split(line, ~r/\s*[=:]\s*/, parts: 2)],
        into: %{},
        do: {key, value}
  end

  @doc """
  Returns the keys that a `.properties` file defines, sorted and without
  duplicates, following the rules of `java.util.Properties`: logical lines
  joined at a trailing unpaired backslash, comments, keys ending at the
  first unescaped `=`, `:` or whitespace, and escapes such as `\\uXXXX`.

  Values are deliberately not returned: they may hold secrets. Content that
  is not valid UTF-8 is read as ISO-8859-1, the encoding of
  `Properties.load(InputStream)`.
  """
  @spec keys(binary()) :: [String.t()]
  def keys(content) do
    content
    |> text_of()
    |> String.split(~r/\r\n|\r|\n/)
    |> logical_lines([])
    |> Enum.map(&key/1)
    |> Enum.reject(&(&1 == ""))
    |> Enum.uniq()
    |> Enum.sort()
  end

  defp text_of(content) do
    if String.valid?(content),
      do: content,
      else: :unicode.characters_to_binary(content, :latin1)
  end

  defp logical_lines([], acc), do: Enum.reverse(acc)

  defp logical_lines([line | rest], acc) do
    line = trim_blanks(line)

    if line == "" or String.starts_with?(line, ["#", "!"]),
      do: logical_lines(rest, acc),
      else: continue(line, rest, acc)
  end

  defp continue(line, rest, acc) do
    if continued?(line) do
      case rest do
        [next | more] ->
          joined = String.slice(line, 0..-2//1) <> trim_blanks(next)
          continue(joined, more, acc)

        [] ->
          logical_lines([], [String.slice(line, 0..-2//1) | acc])
      end
    else
      logical_lines(rest, [line | acc])
    end
  end

  defp trim_blanks(line), do: String.replace(line, ~r/\A[ \t\f]+/, "")

  # A line continues if it ends in an odd number of backslashes.
  defp continued?(line) do
    trailing = line |> String.reverse() |> String.graphemes() |> Enum.take_while(&(&1 == "\\"))
    rem(length(trailing), 2) == 1
  end

  @hex ~c"0123456789abcdefABCDEF"
  @separators [?=, ?:, ?\s, ?\t, ?\f]

  defp key(line), do: line |> text(true, []) |> elem(0)

  # The text up to the first unescaped separator (if `stop`), with escapes
  # resolved, and the rest of the line from that separator.
  defp text(<<>>, _stop, acc), do: {IO.iodata_to_binary(Enum.reverse(acc)), ""}

  defp text(<<c, _::binary>> = rest, true, acc) when c in @separators,
    do: {IO.iodata_to_binary(Enum.reverse(acc)), rest}

  # Only four ASCII hex digits make a `\\uXXXX` escape; anything else after
  # `\\u` is malformed (Java rejects it) and is dropped together with the
  # `\\u`, without splitting a multi-byte character.
  defp text(<<?\\, ?u, a, b, c, d, rest::binary>>, stop, acc)
       when a in @hex and b in @hex and c in @hex and d in @hex do
    case String.to_integer(<<a, b, c, d>>, 16) do
      cp when cp in 0..0xD7FF or cp in 0xE000..0xFFFF -> text(rest, stop, [<<cp::utf8>> | acc])
      _ -> text(rest, stop, acc)
    end
  end

  defp text(<<?\\, ?u, rest::binary>>, stop, acc), do: text(rest, stop, acc)

  defp text(<<?\\, c::utf8, rest::binary>>, stop, acc),
    do: text(rest, stop, [unescape(c) | acc])

  defp text(<<?\\>>, stop, acc), do: text(<<>>, stop, acc)
  defp text(<<c::utf8, rest::binary>>, stop, acc), do: text(rest, stop, [<<c::utf8>> | acc])
  # Not reachable for text from `keys/1`, which is valid UTF-8; kept so that
  # no byte sequence can stop the reader.
  defp text(<<_, rest::binary>>, stop, acc), do: text(rest, stop, acc)

  # `key = value`, `key: value` or `key value`: blanks, then at most one
  # `=` or `:`, then blanks separate the key from the value.
  defp entry(line) do
    {key, rest} = text(line, true, [])
    rest = String.replace(rest, ~r/\A[ \t\f]*[=:]?[ \t\f]*/, "", global: false)
    {value, ""} = text(rest, false, [])
    {key, value}
  end

  defp unescape(?t), do: "\t"
  defp unescape(?n), do: "\n"
  defp unescape(?r), do: "\r"
  defp unescape(?f), do: "\f"
  defp unescape(c), do: <<c::utf8>>

  @doc ~S"""
  Returns the entries of a `.properties` file as `{key, value}` pairs, in
  the order of the file, read by the same rules as `keys/1`. A key may
  occur more than once; `java.util.Properties` keeps the last value.

  Values may hold secrets. Callers MUST NOT record them; the
  specification says what may be derived from them (configuration
  values, in its data model).

      iex> SdmapJavaArchive.Properties.entries("a = 1\nb:x=y\nc\n")
      [{"a", "1"}, {"b", "x=y"}, {"c", ""}]
  """
  @spec entries(binary()) :: [{String.t(), String.t()}]
  def entries(content) do
    content
    |> text_of()
    |> String.split(~r/\r\n|\r|\n/)
    |> logical_lines([])
    |> Enum.map(&entry/1)
    |> Enum.reject(&(elem(&1, 0) == ""))
  end

  @doc "Parses the main section of a JAR manifest."
  @spec parse_manifest(binary()) :: %{String.t() => String.t()}
  def parse_manifest(content) do
    content
    |> lines()
    |> Enum.take_while(&(&1 != ""))
    |> Enum.reduce([], fn
      " " <> more, [{key, value} | rest] -> [{key, value <> more} | rest]
      line, acc -> pair(line, acc)
    end)
    |> Map.new()
  end

  defp pair(line, acc) do
    case String.split(line, ": ", parts: 2) do
      [key, value] -> [{key, value} | acc]
      _ -> acc
    end
  end

  defp lines(content) do
    if String.valid?(content), do: String.split(content, ~r/\r\n|\r|\n/), else: []
  end
end
