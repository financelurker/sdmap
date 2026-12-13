# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

ExUnit.start()

defmodule SdmUml.TestHelper do
  @moduledoc false

  alias SdmSdk.{Element, Link}

  # The sample app as the JAR and Spring analyzers see it: the golden files
  # of both plugins, with the Spring enrichments applied as the core does.
  @goldens [
    Path.expand("../../../plugins/jar/test/golden/sample-app.jsonl", __DIR__),
    Path.expand("../../../plugins/spring/test/golden/sample-app.jsonl", __DIR__)
  ]

  @doc "The elements and links of the sample app."
  def sample_app do
    lines =
      Enum.flat_map(@goldens, &(&1 |> File.read!() |> String.split("\n", trim: true)))
      |> Enum.map(&JSON.decode!/1)

    enrichments = for l <- lines, Map.has_key?(l, "enrich"), do: l

    elements =
      for l <- lines, Map.has_key?(l, "id") do
        e = %Element{
          id: l["id"],
          type: l["type"],
          key: l["key"],
          name: l["name"],
          source: l["source"],
          parent: l["parent"],
          layers: l["layers"],
          visibility: l["visibility"],
          attributes: l["attributes"]
        }

        Enum.reduce(enrichments, e, fn
          %{"enrich" => id} = en, %Element{id: id} = e ->
            %{
              e
              | layers: Enum.sort(Enum.uniq(e.layers ++ en["layers"])),
                attributes: Map.merge(e.attributes, en["attributes"])
            }

          _, e ->
            e
        end)
      end

    links =
      for l <- lines,
          Map.has_key?(l, "from"),
          do: Link.new(l["type"], l["from"], l["to"], l["attributes"])

    {elements, links}
  end

  @doc "An element with an id derived from type and key."
  def element(type, key, opts \\ []), do: Element.new(type, "test", key, opts)
end
