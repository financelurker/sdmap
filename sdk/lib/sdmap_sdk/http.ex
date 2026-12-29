# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmapSdk.Http do
  @moduledoc """
  Helpers for the operations of the technology `http`
  (`spec/docs/technologies/http.md`) in the map.
  """

  alias SdmapSdk.Analyzer.Input

  @doc """
  The namespaces of the `http` operations that the code of each source
  exposes, by source, sorted; `nil` for operations without one.
  """
  @spec namespaces(Input.t()) :: %{String.t() => [String.t() | nil]}
  def namespaces(input) do
    exposed = for l <- input.links, l.type == "exposes", into: MapSet.new(), do: l.to

    input.elements
    |> Enum.filter(fn e ->
      e.type == "operation" and MapSet.member?(exposed, e.id) and
        e.attributes["contract"]["technology"] == "http"
    end)
    |> Enum.group_by(& &1.source, & &1.attributes["contract"]["namespace"])
    |> Map.new(fn {source, ns} -> {source, ns |> Enum.uniq() |> Enum.sort_by(&(&1 || ""))} end)
  end
end
