# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJson do
  @moduledoc """
  Output `json`: writes the map as one JSON document, `map.json`, in the
  form of the specification's map schema (`map.schema.json`): the
  specification version, the map's name, its sources with their
  acquisition mode and snapshot, its analyzers with their version and
  status, and its elements and links; and, if the configuration lists
  inferencers, the inferencers with their version and status and the
  estimates (`inferences`), apart from the facts.

  The document is canonical JSON (`SdmapSpec.CanonicalJson`): object members
  sorted, no insignificant white space, followed by a line feed. Elements
  are sorted by id and links by their ends and type, so equal maps give
  byte-identical files. Other tools, and later other maps, can read it.

  The document holds the whole map. The output has no options.
  """

  @behaviour SdmapSdk.Output

  alias SdmapSdk.{Element, Inference, Link}

  @impl true
  def type, do: "json"

  @impl true
  def sdk_version, do: "0.1.0"

  @impl true
  def validate_options(options) do
    case Map.keys(options) |> Enum.sort() do
      [] -> :ok
      keys -> {:error, for(k <- keys, do: {"/" <> k, "is not an option of the json output"})}
    end
  end

  @impl true
  def render(input, _options) do
    {:ok, [{"map.json", [SdmapSpec.CanonicalJson.encode!(document(input)), "\n"]}]}
  end

  @doc "The map document of an output's input, as JSON values."
  @spec document(SdmapSdk.Output.Input.t()) :: map()
  def document(input) do
    input |> facts() |> Map.merge(estimates(input))
  end

  defp estimates(%{inferencers: nil}), do: %{}

  defp estimates(input) do
    %{
      "inferencers" =>
        input.inferencers
        |> Enum.sort_by(& &1.type)
        |> Enum.map(
          &%{"type" => &1.type, "version" => &1.version, "status" => to_string(&1.status)}
        ),
      "inferences" => input.inferences |> Enum.sort_by(& &1.id) |> Enum.map(&Inference.to_json/1)
    }
  end

  defp facts(input) do
    %{
      "spec_version" => SdmapSpec.version(),
      "name" => input.name,
      "sources" =>
        input.sources
        |> Enum.sort_by(& &1.id)
        |> Enum.map(
          &%{
            "id" => &1.id,
            "type" => &1.type,
            "mode" => to_string(&1.mode),
            "snapshot" => &1.snapshot
          }
        ),
      "analyzers" =>
        input.analyzers
        |> Enum.sort_by(& &1.type)
        |> Enum.map(
          &%{"type" => &1.type, "version" => &1.version, "status" => to_string(&1.status)}
        ),
      "elements" => input.elements |> Enum.sort_by(& &1.id) |> Enum.map(&Element.to_json/1),
      "links" => input.links |> Enum.sort_by(&Link.sort_key/1) |> Enum.map(&Link.to_json/1)
    }
  end
end
