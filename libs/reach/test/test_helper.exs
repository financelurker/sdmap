# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

ExUnit.start()

defmodule SdmapReach.TestHelper do
  @moduledoc false

  alias SdmapSdk.{Element, Link}

  @doc """
  The elements and links of the injection app (beans that get each other
  injected in the ways Spring knows) as the JAR and Spring analyzers found
  them: the golden files of both plugins, with the Spring enrichments
  applied as the core does.
  """
  def injection_app do
    lines =
      for plugin <- ["jar", "spring"],
          path =
            Path.expand("../../../plugins/#{plugin}/test/golden/injection-app.jsonl", __DIR__),
          line <- path |> File.read!() |> String.split("\n", trim: true),
          do: JSON.decode!(line)

    enrichments = for %{"enrich" => id} = l <- lines, into: %{}, do: {id, l}

    elements =
      for %{"id" => id} = l <- lines do
        en = Map.get(enrichments, id, %{"layers" => [], "attributes" => %{}})

        %Element{
          id: id,
          type: l["type"],
          key: l["key"],
          name: l["name"],
          source: l["source"],
          parent: l["parent"],
          layers: Enum.sort(Enum.uniq(l["layers"] ++ en["layers"])),
          attributes: Map.merge(l["attributes"], en["attributes"])
        }
      end

    links =
      for %{"from" => from} = l <- lines, do: Link.new(l["type"], from, l["to"], l["attributes"])

    {elements, links}
  end
end
