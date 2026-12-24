# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

ExUnit.start()

defmodule SdmapUml.TestHelper do
  @moduledoc false

  use ExUnitProperties

  alias SdmapSdk.{Element, Link}

  # The sample app as the JAR and Spring analyzers see it: the golden files
  # of both plugins, with the Spring enrichments applied as the core does.
  @goldens [
    Path.expand("../../../plugins/jar/test/golden/sample-app.jsonl", __DIR__),
    Path.expand("../../../plugins/spring/test/golden/sample-app.jsonl", __DIR__)
  ]

  @doc """
  The elements and links of the sample app, as the view `code` shows them
  (without the Spring beans).
  """
  def sample_app do
    {elements, links} = sample_app(:raw)
    layers = elements |> Enum.flat_map(& &1.layers) |> Enum.uniq() |> Enum.sort()
    SdmapUml.View.project(elements, links, %{name: "code", layers: layers, abstractions: []})
  end

  @doc """
  The elements and links of the sample app in a view with the given
  abstractions, such as `["templates"]`: the templates in place of the
  files they stand for.
  """
  def sample_app_with(abstractions) do
    {elements, links} = sample_app(:raw)
    layers = elements |> Enum.flat_map(& &1.layers) |> Enum.uniq() |> Enum.sort()

    SdmapUml.View.project(elements, links, %{
      name: "view",
      layers: layers,
      abstractions: abstractions
    })
  end

  @doc "The elements and links of the sample app as the analyzers found them."
  def sample_app(:raw) do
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

  @doc "A random map with names made of characters that mean something to Mermaid, Markdown or HTML."
  def hostile_map do
    name =
      StreamData.string(
        Enum.concat([~c"aZ09 _.$#%{}()[]<>\"'`|;:*~+-=/\\\n", [?ä, ?«, ?», 0x1F600]]),
        min_length: 1,
        max_length: 12
      )

    gen all(
          # Small generation sizes repeat names often; the default of 10 tries can run out
          # before eight distinct names exist.
          names <- StreamData.uniq_list_of(name, min_length: 8, max_length: 20, max_tries: 1_000),
          picks <-
            StreamData.list_of(
              StreamData.tuple({StreamData.integer(0..100), StreamData.integer(0..100)}),
              max_length: 20
            )
        ) do
      build_map(names, picks)
    end
  end

  defp build_map(names, picks) do
    [n1, n2, n3, n4, n5, n6, n7, n8 | more] = names
    artifact = element("artifact", "app.jar", name: n1)
    package = element("namespace", "p", name: n2, parent: artifact.id)

    class =
      element("unit", "p.C",
        name: n3,
        parent: package.id,
        attributes: %{
          "kind" => "class",
          "access" => ["public", "abstract"],
          "fields" => [%{"name" => n4, "type" => n5, "access" => ["private", "static"]}],
          "s" => %{"stereotypes" => [n6]}
        }
      )

    inner =
      element("unit", "p.C$I", name: n7, parent: class.id, attributes: %{"kind" => "interface"})

    method =
      element("function", "p.C#m(int)",
        name: "m",
        parent: class.id,
        attributes: %{
          "parameters" => [n8],
          "returns" => n5,
          "access" => ["protected"],
          "s" => %{"roles" => [n4]}
        }
      )

    extra =
      for {text, i} <- Enum.with_index(more) do
        case rem(i, 5) do
          0 ->
            element("operation", "http - GET " <> text,
              name: text,
              parent: artifact.id,
              attributes: %{
                "contract" => %{"technology" => "http"},
                "http" => %{"path" => text, "produces" => [text]}
              }
            )

          1 ->
            element("config_property", text,
              parent: artifact.id,
              attributes: %{"profiles" => [text]}
            )

          2 ->
            element("dataset", "sql - " <> text,
              name: text,
              parent: artifact.id,
              attributes: %{
                "contract" => %{"technology" => "sql"},
                "shape" => "table",
                "sql" => %{
                  "columns" => [%{"name" => text, "type" => text}],
                  "primary_key" => [text]
                }
              }
            )

          3 ->
            element("resource_file", "x/" <> text <> "/y", parent: artifact.id)

          4 ->
            element(text, text, parent: artifact.id)
        end
      end

    elements = [artifact, package, class, inner, method | extra]
    ids = Enum.map(elements, & &1.id)
    types = ["calls", "exposes", "references", "renders", Enum.at(names, 3)]

    links =
      for {a, b} <- picks,
          from = Enum.at(ids, rem(a, length(ids))),
          to = Enum.at(ids, rem(b, length(ids))),
          from != to do
        Link.new(Enum.at(types, rem(a + b, length(types))), from, to, %{
          "heuristic" => rem(a, 2) == 0
        })
      end
      |> Enum.concat(
        # The method serves every operation, so that all are in the API.
        for(e <- extra, e.type == "operation", do: Link.new("exposes", method.id, e.id))
      )
      |> Enum.uniq_by(&{&1.from, &1.type, &1.to})

    {elements, links}
  end

  @doc "An element with an id derived from type and key."
  def element(type, key, opts \\ []), do: Element.new(type, "test", key, opts)
end
