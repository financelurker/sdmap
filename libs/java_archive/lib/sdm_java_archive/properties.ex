# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmJavaArchive.Properties do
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
    text =
      if String.valid?(content),
        do: content,
        else: :unicode.characters_to_binary(content, :latin1)

    text
    |> String.split(~r/\r\n|\r|\n/)
    |> logical_lines([])
    |> Enum.map(&key/1)
    |> Enum.reject(&(&1 == ""))
    |> Enum.uniq()
    |> Enum.sort()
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

  defp key(line), do: key(line, [])

  defp key(<<>>, acc), do: IO.iodata_to_binary(Enum.reverse(acc))
  defp key(<<c, _::binary>>, acc) when c in [?=, ?:, ?\s, ?\t, ?\f], do: key(<<>>, acc)

  # Only four ASCII hex digits make a `\\uXXXX` escape; anything else after
  # `\\u` is malformed (Java rejects it) and is dropped together with the
  # `\\u`, without splitting a multi-byte character.
  defp key(<<?\\, ?u, a, b, c, d, rest::binary>>, acc)
       when a in @hex and b in @hex and c in @hex and d in @hex do
    case String.to_integer(<<a, b, c, d>>, 16) do
      cp when cp in 0..0xD7FF or cp in 0xE000..0xFFFF -> key(rest, [<<cp::utf8>> | acc])
      _ -> key(rest, acc)
    end
  end

  defp key(<<?\\, ?u, rest::binary>>, acc), do: key(rest, acc)

  defp key(<<?\\, c::utf8, rest::binary>>, acc), do: key(rest, [unescape(c) | acc])
  defp key(<<?\\>>, acc), do: key(<<>>, acc)
  defp key(<<c::utf8, rest::binary>>, acc), do: key(rest, [<<c::utf8>> | acc])
  # Not reachable for text from `keys/1`, which is valid UTF-8; kept so that
  # no byte sequence can stop the reader.
  defp key(<<_, rest::binary>>, acc), do: key(rest, acc)

  defp unescape(?t), do: "\t"
  defp unescape(?n), do: "\n"
  defp unescape(?r), do: "\r"
  defp unescape(?f), do: "\f"
  defp unescape(c), do: <<c::utf8>>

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
