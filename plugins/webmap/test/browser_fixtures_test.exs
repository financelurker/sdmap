# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmWebmap.BrowserFixturesTest do
  @moduledoc """
  Writes the web maps that the browser tests (`test/browser/`) open:

    * `sample-app`: the sample app of the JAR plugin, as the JAR and Spring
      analyzers see it
    * `hostile`: random maps with names full of characters that mean
      something to HTML, SVG and JavaScript
    * `large`: 20,000 classes in 400 packages, to check that the page loads
      only what it shows

  Run with `SDM_BROWSER_FIXTURES=<dir> mix test --only browser_fixtures`.
  """

  use ExUnit.Case, async: true

  alias SdmSdk.{Element, Link}

  @moduletag :browser_fixtures

  @goldens [
    Path.expand("../../jar/test/golden/sample-app.jsonl", __DIR__),
    Path.expand("../../spring/test/golden/sample-app.jsonl", __DIR__)
  ]

  setup do
    case System.get_env("SDM_BROWSER_FIXTURES") do
      nil -> flunk("set SDM_BROWSER_FIXTURES to the directory to write to")
      dir -> [dir: dir]
    end
  end

  test "writes the sample app", %{dir: dir} do
    {elements, links} = sample_app()
    write(Path.join(dir, "sample-app"), "Sample app", elements, links)
  end

  test "writes a map with hostile names", %{dir: dir} do
    {elements, links} = hostile_map()
    write(Path.join(dir, "hostile"), "<script>alert(1)</script> & \"co\"", elements, links)
  end

  @tag timeout: :infinity
  test "writes a large map", %{dir: dir} do
    {elements, links} = large(400, 50)
    write(Path.join(dir, "large"), "Large map", elements, links)
  end

  # The views are the defaults a core derives: augmented (all
  # abstractions), if there are any, then code.
  defp write(dir, name, elements, links) do
    layers = elements |> Enum.flat_map(& &1.layers) |> Enum.uniq() |> Enum.sort()
    from = for %{type: "represents", from: f} <- links, into: MapSet.new(), do: f

    abstractions =
      elements
      |> Enum.filter(&MapSet.member?(from, &1.id))
      |> Enum.flat_map(& &1.layers)
      |> Enum.uniq()
      |> Enum.sort()

    input = %SdmSdk.Output.Input{
      name: name,
      sources: [%{id: "app", type: "jar", mode: :pinned, snapshot: String.duplicate("0", 64)}],
      elements: Enum.sort_by(elements, & &1.id),
      links: Enum.sort_by(links, &Link.sort_key/1),
      visibility_levels: ["public"],
      views:
        if(abstractions == [],
          do: [],
          else: [%{name: "augmented", layers: layers, abstractions: abstractions}]
        ) ++ [%{name: "code", layers: layers, abstractions: []}]
    }

    {:ok, files} = SdmWebmap.render(input, %{})
    File.rm_rf!(dir)

    for {path, content} <- files do
      file = Path.join(dir, path)
      File.mkdir_p!(Path.dirname(file))
      File.write!(file, content)
    end
  end

  # The golden files of both plugins, with the Spring enrichments applied
  # as the core does.
  defp sample_app do
    lines =
      @goldens
      |> Enum.flat_map(&(&1 |> File.read!() |> String.split("\n", trim: true)))
      |> Enum.map(&JSON.decode!/1)

    enrichments = for l <- lines, Map.has_key?(l, "enrich"), into: %{}, do: {l["enrich"], l}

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

        case enrichments[e.id] do
          nil ->
            e

          en ->
            %{
              e
              | layers: Enum.sort(Enum.uniq(e.layers ++ en["layers"])),
                attributes: Map.merge(e.attributes, en["attributes"])
            }
        end
      end

    links =
      for l <- lines,
          Map.has_key?(l, "from"),
          do: Link.new(l["type"], l["from"], l["to"], l["attributes"])

    {elements, links}
  end

  @nasty [
    "<script>alert(1)</script>",
    "\"><img src=x onerror=alert(1)>",
    "</text><foreignObject>",
    "a\nb\tc",
    "&amp;&lt;",
    "${x}`y`",
    "javascript:alert(1)",
    "表表表表表表表表表表表表表表表表表表表表表表表表表表表表表表",
    "😀😀😀😀😀😀😀😀😀😀😀😀😀😀😀😀😀😀😀😀",
    String.duplicate("VeryLongName", 20)
  ]

  # The hostile elements, and a method with a hostile name in each class:
  # each calls the next, the last calls the first, and the first serves the
  # first endpoint, so that its sequence shows every name. The last method
  # serves the other endpoints, so that all are in the API.
  defp hostile_map do
    elements = hostile_elements()
    classes = for e <- elements, e.type == "class", do: e
    endpoint = Enum.find(elements, &(&1.type == "operation" and &1.key == "http - GET /0"))

    methods =
      for {c, i} <- Enum.with_index(classes) do
        Element.new("method", "app", "p.C#{i}#m()", name: Enum.at(@nasty, i), parent: c.id)
      end

    calls =
      for {m, i} <- Enum.with_index(methods) do
        Link.new("calls", m.id, Enum.at(methods, rem(i + 1, length(methods))).id, %{"order" => 0})
      end

    others =
      for e <- elements,
          e.type == "operation",
          e.id != endpoint.id,
          do: Link.new("exposes", List.last(methods).id, e.id)

    {elements ++ methods, [Link.new("exposes", hd(methods).id, endpoint.id) | calls ++ others]}
  end

  defp hostile_elements do
    artifact = Element.new("artifact", "app", "artifact", name: Enum.at(@nasty, 0))
    package = Element.new("package", "app", "p", name: Enum.at(@nasty, 1), parent: artifact.id)

    classes =
      for {text, i} <- Enum.with_index(@nasty) do
        Element.new("class", "app", "p.C#{i}",
          name: text,
          parent: package.id,
          layers: [text],
          attributes: %{
            "kind" => "class",
            "access" => ["public"],
            "fields" => [%{"name" => text, "type" => text, "access" => ["private"]}],
            "x" => %{"stereotypes" => [text]}
          }
        )
      end

    others =
      for {text, i} <- Enum.with_index(@nasty) do
        [
          Element.new("operation", "app", "http - GET /#{i}", name: text, parent: artifact.id),
          Element.new("config_property", "app", "#{i}.#{text}", parent: artifact.id),
          Element.new("resource_file", "app", "static/#{i}/#{text}", parent: artifact.id)
        ]
      end

    [artifact, package | classes] ++ List.flatten(others)
  end

  # Packages of classes with fields and methods. Class c of package p uses
  # classes c/2 and c/3 of its package and class c of package p/2, so uses
  # go up a few levels, as in real code.
  @doc false
  def large(packages, classes_per_package) do
    artifact = Element.new("artifact", "app", "artifact", name: "large-app 1.0")

    {elements, links} =
      for p <- 1..packages, reduce: {[artifact], []} do
        {elements, links} ->
          {package_elements, package_links} = large_package(p, classes_per_package, artifact)
          {package_elements ++ elements, package_links ++ links}
      end

    {elements, Enum.uniq_by(links, &Link.sort_key/1)}
  end

  defp large_package(p, classes_per_package, artifact) do
    package =
      Element.new("package", "app", "com.example.p#{p}", parent: artifact.id, layers: ["java"])

    parts = for c <- 1..classes_per_package, do: large_class(p, c, package)

    {[package | Enum.flat_map(parts, &elem(&1, 0))], Enum.flat_map(parts, &elem(&1, 1))}
  end

  defp large_class(p, c, package) do
    key = "com.example.p#{p}.Class#{c}"

    fields =
      for f <- 1..3,
          do: %{"name" => "field#{f}", "type" => "java.lang.String", "access" => ["private"]}

    class =
      Element.new("class", "app", key,
        name: "Class#{c}",
        parent: package.id,
        layers: ["java"],
        attributes: %{"kind" => "class", "access" => ["public"], "fields" => fields}
      )

    methods =
      for m <- 1..5 do
        Element.new("method", "app", "#{key}#method#{m}()V",
          name: "method#{m}()",
          parent: class.id,
          layers: ["java"],
          attributes: %{"access" => ["public"], "parameters" => [], "returns" => "void"}
        )
      end

    targets = [
      "com.example.p#{p}.Class#{max(div(c, 2), 1)}",
      "com.example.p#{p}.Class#{max(div(c, 3), 1)}",
      "com.example.p#{max(div(p, 2), 1)}.Class#{c}"
    ]

    links =
      for t <- targets, t != key do
        Link.new("references", class.id, Element.new("class", "app", t).id)
      end

    {[class | methods], links}
  end
end
