# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmJavaArchive.Properties do
  @moduledoc """
  Reads the simple `key=value` files found in JARs: `pom.properties` and the
  main section of `META-INF/MANIFEST.MF` (`Key: value`, with continuation
  lines that start with a space).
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
