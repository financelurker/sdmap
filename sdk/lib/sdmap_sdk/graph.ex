# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmapSdk.Graph do
  @moduledoc """
  The attribute `graph` of a `dataset`: the nodes or relationships of a
  graph database (see the specification's "Attributes of graph data").

  Several analyzers may each know a part of it, from different code, so
  an enrichment may add to it (`SdmapSdk.Enrichment`).
  """

  @doc """
  What several values of the attribute for the same `dataset` say
  together, in any order: every property once, with the first of its types
  if they differ, every name of the identifier and every end. The kind is
  that of the first.

      iex> SdmapSdk.Graph.join([
      ...>   %{"kind" => "node", "properties" => [%{"name" => "title"}]},
      ...>   %{"kind" => "node", "properties" => [%{"name" => "title", "type" => "String"}]}
      ...> ])
      %{"kind" => "node", "properties" => [%{"name" => "title", "type" => "String"}]}
  """
  @spec join([map(), ...]) :: map()
  def join([%{"kind" => kind} | _] = graphs) do
    all = fn key -> graphs |> Enum.flat_map(&(&1[key] || [])) |> Enum.uniq() end

    joined = %{
      "properties" => properties(all.("properties")),
      "identifier" => Enum.sort(all.("identifier")),
      "ends" => Enum.sort_by(all.("ends"), &{&1["from"] || "", &1["to"] || ""})
    }

    joined |> Map.reject(fn {_, list} -> list == [] end) |> Map.put("kind", kind)
  end

  defp properties(list) do
    list
    |> Enum.group_by(& &1["name"], & &1["type"])
    |> Enum.sort()
    |> Enum.map(fn {name, types} ->
      case types |> Enum.reject(&is_nil/1) |> Enum.sort() do
        [] -> %{"name" => name}
        [type | _] -> %{"name" => name, "type" => type}
      end
    end)
  end
end
