# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCore.DatasetNames do
  @moduledoc """
  Names tables that share their name so that they can be told apart.

  An analyzer names a table without its schema. Only the whole map shows
  whether another schema has a table of the same name, so it is decided
  here, once, for every output.
  """

  alias SdmapSdk.Element

  @doc """
  Puts the schema in front of the name of each table whose name another
  table of the same technology with another address has too, in any case of
  letters. A table that names no schema keeps its name.
  """
  @spec qualify([Element.t()]) :: [Element.t()]
  def qualify(elements) do
    addresses =
      for %Element{attributes: %{"shape" => "table", "contract" => contract}} = e <- elements,
          reduce: %{} do
        acc -> Map.update(acc, group(e), [contract["address"]], &[contract["address"] | &1])
      end

    shared =
      for {group, list} <- addresses,
          match?([_, _ | _], Enum.uniq(list)),
          into: MapSet.new(),
          do: group

    if MapSet.size(shared) == 0, do: elements, else: Enum.map(elements, &qualify(&1, shared))
  end

  defp qualify(%Element{attributes: %{"shape" => "table", "contract" => contract}} = e, shared) do
    schema = String.replace_suffix(contract["address"], String.downcase(e.name), "")

    if MapSet.member?(shared, group(e)) and String.ends_with?(schema, "."),
      do: %{e | name: schema <> e.name},
      else: e
  end

  defp qualify(element, _shared), do: element

  defp group(e), do: {e.attributes["contract"]["technology"], String.downcase(e.name)}
end
