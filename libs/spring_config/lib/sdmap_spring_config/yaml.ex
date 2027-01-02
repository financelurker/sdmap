# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpringConfig.Yaml do
  @moduledoc """
  Reads the configuration keys of a Spring Boot YAML file
  (`application.yml`) and, for `entries/1`, their single-line scalar
  values.

  `SdmapYaml` reads the file and says what it skips. This module joins
  nested keys with dots as Spring does (`server:` / `port: 8080` is
  `server.port`).
  """

  @doc """
  The keys of a YAML file, sorted and without duplicates, and the lines it
  skipped.

      iex> SdmapSpringConfig.Yaml.keys("server:\\n  port: 8080\\nspring:\\n  datasource:\\n    url: x # db\\n")
      {["server.port", "spring.datasource.url"], []}
      iex> SdmapSpringConfig.Yaml.keys("a:\\n  - x\\n  - y\\nb: [1, 2]\\n---\\nc: |\\n  text: no\\n")
      {["a", "b", "c"], []}
  """
  @spec keys(binary()) :: {[String.t()], [SdmapYaml.problem()]}
  def keys(content) do
    {entries, problems} = entries(content)
    {entries |> Enum.map(& &1.key) |> Enum.uniq() |> Enum.sort(), problems}
  end

  @typedoc """
  An entry of a YAML file: its key, its scalar value or `nil`, and the
  number of its document in the file, from 0.
  """
  @type entry :: %{key: String.t(), value: String.t() | nil, document: non_neg_integer()}

  @doc """
  The entries of a YAML file in the order of the file, and the lines it
  skipped. Values may hold secrets: callers MUST NOT record them.

      iex> SdmapSpringConfig.Yaml.entries("a:\\n  b: x\\n  '[c.d]': [1]\\n")
      {[%{key: "a.b", value: "x", document: 0}, %{key: "a[c.d]", value: nil, document: 0}], []}
  """
  @spec entries(binary()) :: {[entry()], [SdmapYaml.problem()]}
  def entries(content) do
    {entries, problems} = SdmapYaml.entries(content)

    {for(e <- entries, do: %{key: key(e.path), value: e.value, document: e.document}), problems}
  end

  # A key in brackets follows its parent without a dot. A sequence without
  # a key above it has no entry, so no path is empty.
  defp key([first | rest]), do: IO.iodata_to_binary([first | Enum.map(rest, &below/1)])

  defp below("[" <> _ = key), do: key
  defp below(key), do: [".", key]
end
