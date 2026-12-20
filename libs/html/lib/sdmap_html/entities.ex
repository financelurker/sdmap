# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapHtml.Entities do
  @moduledoc """
  The named character references of HTML, such as `&amp;` and `&nbsp;`.

  The table is the one of the WHATWG HTML standard, 2,231 names: 2,125
  with a semicolon and 106 legacy names that also work without one. It is
  read at compile time from `vendor/entities/`, the files `entities.json`
  and `legacy.json` of the npm package `entities` 3.0.1 by Felix Böhm
  (BSD-2-Clause, see `vendor/entities/LICENSE`).
  """

  @dir Path.expand("../../vendor/entities", __DIR__)
  @external_resource Path.join(@dir, "entities.json")
  @external_resource Path.join(@dir, "legacy.json")

  @table (fn ->
            read = fn name -> @dir |> Path.join(name) |> File.read!() |> JSON.decode!() end
            with_semicolon = for {k, v} <- read.("entities.json"), into: %{}, do: {k <> ";", v}
            Map.merge(with_semicolon, read.("legacy.json"))
          end).()

  @max_length @table |> Map.keys() |> Enum.map(&byte_size/1) |> Enum.max()

  @doc """
  The text a name stands for, such as `"&"` for `"amp;"` or for the legacy
  `"amp"`, or `nil`. Names with a semicolon include it.
  """
  @spec lookup(String.t()) :: String.t() | nil
  def lookup(name), do: Map.get(@table, name)

  @doc "The length in bytes of the longest name, including its semicolon."
  @spec max_length() :: pos_integer()
  def max_length, do: @max_length

  @doc "The number of names in the table."
  @spec count() :: pos_integer()
  def count, do: map_size(@table)
end
