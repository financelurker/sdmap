# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJsAnalyzer.AnalyzerTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  import SdmapJsAnalyzer.TestHelper

  alias SdmapJsAnalyzer.Analyzer
  alias SdmapSdk.{Element, Link}
  alias SdmapSpec.{CanonicalJson, Contract}

  doctest SdmapJsAnalyzer
  doctest SdmapJsAnalyzer.Handler

  @golden Path.expand("golden/petclinic.jsonl", __DIR__)
  @details "templates/owners/ownerDetails.html"
  @path "BOOT-INF/classes/" <> @details

  defp analyze(input) do
    {:ok, c} = Analyzer.analyze(input)
    c
  end

  defp canonical(c) do
    elements = c.elements |> Enum.sort_by(& &1.id) |> Enum.map(&Element.to_json/1)
    links = c.links |> Enum.sort_by(&Link.sort_key/1) |> Enum.map(&Link.to_json/1)

    enrichments =
      for e <- Enum.sort_by(c.enrichments, & &1.element),
          do: %{"enrich" => e.element, "layers" => e.layers, "attributes" => e.attributes}

    diagnostics =
      for d <- c.diagnostics,
          do: %{
            "code" => Atom.to_string(d.code),
            "message" => d.message,
            "location" => d.location
          }

    Enum.map_join(
      elements ++ links ++ enrichments ++ diagnostics,
      &(CanonicalJson.encode!(&1) <> "\n")
    )
  end

  # What each element offers and requests, by the element's key.
  defp offers(c) do
    input = input()
    names = Map.new(input.elements ++ c.elements, &{&1.id, &1})

    for l <- c.links, l.type in ["offers", "requests"] do
      {names[l.from].key |> String.replace_prefix(@details <> " > ", ""), l.type,
       names[l.to].name, l.attributes}
    end
    |> Enum.sort()
  end

  defp diagnostics(c) do
    for e <- c.enrichments, d <- e.attributes["diagnostics"] || [], do: {d["code"], d["detail"]}
  end

  setup_all do
    %{c: analyze(input())}
  end

  test "matches the golden file", %{c: c} do
    actual = canonical(c)
    if System.get_env("SDMAP_UPDATE_GOLDEN") == "1", do: File.write!(@golden, actual)

    assert actual == File.read!(@golden),
           "golden file differs; run with SDMAP_UPDATE_GOLDEN=1 to update it and review the diff"
  end

  test "handlers offer the page's functions and navigations", %{c: c} do
    assert offers(c) == [
             {"a cancel", "offers", "script leave", %{"event" => "click"}},
             {"a print", "offers", "script owners.print", %{"event" => "click"}},
             {"button delete", "offers", "script confirmDelete", %{"event" => "click"}},
             {"button docs", "requests", "GET /owners", %{}},
             {"button new", "offers", "GET /owners/new", %{"event" => "click"}},
             {"button new", "requests", "GET /owners/new", %{}},
             {"form form > button reset", "offers", "script resetForm", %{"event" => "click"}},
             {"select pets", "offers", "script showPet", %{"event" => "change"}}
           ]
  end

  test "a function that a script of the page declares is the page's, by the declaring file" do
    vets =
      ~s|<html><body><button id="remove" type="button" onclick="confirmDelete(2)">Remove</button>| <>
        ~s|<button id="show" type="button" onclick="showPet(1)">Show</button>\n| <>
        ~s|<script>function confirmDelete(id) { return confirm(id) }</script></body></html>|

    layout = ~s|<html><body><script>const showPet = (id) => id</script></body></html>|
    vets_key = "templates/vets/vetList.html"
    layout_path = "BOOT-INF/classes/templates/fragments/layout.html"

    input =
      input(files: files() ++ [{vets_key, vets}, {"templates/fragments/layout.html", layout}])

    # The layout's script, as a dialect copies it into the page.
    {offset, length} = :binary.match(layout, "const showPet = (id) => id")
    copied = %{"language" => "js", "kind" => "script", "path" => layout_path, "offset" => offset}
    copied = Map.merge(copied, %{"length" => length, "line" => 1, "column" => offset + 1})

    template =
      Element.new("template", "app", vets_key,
        attributes: %{"path" => "BOOT-INF/classes/" <> vets_key}
      )

    elements =
      for e <- input.elements do
        if e.type == "screen" and e.key == vets_key,
          do: update_in(e.attributes["embedded_code"], &(&1 ++ [copied])),
          else: e
      end

    c = analyze(%{input | elements: [template | elements]})
    names = for e <- c.elements, e.type == "interaction", do: e.name

    assert "script confirmDelete in templates/vets/vetList.html" in names
    # Without a document of the map, the path in the artifact.
    assert ("script showPet in " <> layout_path) in names
    # Owner details declares neither: its calls stay the application's.
    assert "script confirmDelete" in names
    assert "script showPet" in names
  end

  test "a navigation to another host is only requested, in its namespace", %{c: c} do
    [docs] =
      for e <- c.elements,
          e.type == "operation",
          e.attributes["contract"]["namespace"] == "docs.example.com",
          do: e

    assert docs.key == Contract.key("http", "docs.example.com", "GET /owners")
    refute canonical(c) =~ "k=1"
  end

  test "the interactions are web interactions of the application", %{c: c} do
    [delete] = for e <- c.elements, e.name == "script confirmDelete", do: e
    assert delete.type == "interaction"
    assert delete.key == Contract.key("web", "petclinic", "script confirmDelete")
    assert delete.attributes["contract"]["concept"] == "interaction"
  end

  test "what it cannot read is a diagnostic at the screen or area", %{c: c} do
    assert Enum.sort(diagnostics(c)) == [
             {"script_not_analyzed", nil},
             {"script_not_analyzed", nil},
             {"script_not_analyzed", "onchange"},
             {"script_not_analyzed", "onclick"},
             {"unresolved_address", "details"},
             {"unresolved_address", "onclick"}
           ]

    screen = Element.new("screen", "app", @details)
    assert [%{element: id, attributes: %{"diagnostics" => list}}] = c.enrichments
    assert id == screen.id
    assert Enum.all?(list, &(&1["analyzer"] == "js" and &1["path"] == @path))
  end

  test "never copies code", %{c: c} do
    text = canonical(c)
    refute text =~ "querySelector"
    refute text =~ "dataset"
    refute text =~ "x = 1"
  end

  test "makes a map that the specification accepts", %{c: c} do
    input = input()
    by_id = Map.new(input.elements, &{&1.id, &1})

    enriched =
      Enum.reduce(c.enrichments, by_id, fn en, acc ->
        Map.update!(acc, en.element, &%{&1 | attributes: Map.merge(&1.attributes, en.attributes)})
      end)

    map = %{
      "spec_version" => "0.1.0",
      "name" => "Pet clinic",
      "sources" => [
        %{
          "id" => "app",
          "type" => "jar",
          "mode" => "frozen",
          "snapshot" => String.duplicate("0", 64)
        }
      ],
      "analyzers" => [],
      "elements" =>
        (Map.values(enriched) ++ c.elements)
        |> Enum.sort_by(& &1.id)
        |> Enum.map(&Element.to_json/1),
      "links" =>
        (input.links ++ c.links) |> Enum.sort_by(&Link.sort_key/1) |> Enum.map(&Link.to_json/1)
    }

    assert SdmapSpec.validate(:map, map) == :ok
  end

  test "an operation the map has is only linked" do
    {elements, links} = map()
    artifact = Enum.find(elements, &(&1.type == "artifact"))

    op =
      Element.new("operation", "app", Contract.key("http", "petclinic", "GET /owners/new"),
        name: "GET /owners/new",
        parent: artifact.id,
        attributes: %{
          "contract" => Contract.attribute("call", "http", "petclinic", "GET /owners/new")
        }
      )

    c = analyze(input(elements: elements ++ [op], links: links))
    refute Enum.any?(c.elements, &(&1.id == op.id))
    assert Enum.any?(c.links, &(&1.type == "requests" and &1.to == op.id))
  end

  test "applies to a map with code of the language js" do
    assert Analyzer.applies?(input())
    refute Analyzer.applies?(%{input() | elements: [artifact()]})
  end

  test "has no options" do
    assert Analyzer.validate_options(%{}) == :ok

    assert {:error, [{"/max_entries", _}, {"/x", _}]} =
             Analyzer.validate_options(%{"max_entries" => 10, "x" => 1})
  end

  test "reports a source it cannot open" do
    c = analyze(input(jar: "not a zip"))
    assert [%{code: :invalid_jar}] = c.diagnostics
    assert c.elements == []
  end

  test "a file that the source does not have is skipped" do
    {elements, links} = map()
    c = analyze(input(jar: jar([{"other.txt", "x"}]), elements: elements, links: links))
    assert [%{code: :skipped_entry} = d] = c.diagnostics

    assert d.location == %{
             "source" => "app",
             "path" => "BOOT-INF/classes/templates/owners/ownerDetails.html"
           }

    assert offers(c) == []
    assert length(diagnostics(c)) == 15
  end

  property "the result does not depend on the order of elements and links" do
    expected = canonical(analyze(input()))
    {elements, links} = map()

    check all(
            e <- StreamData.constant(elements) |> StreamData.map(&Enum.shuffle/1),
            l <- StreamData.constant(links) |> StreamData.map(&Enum.shuffle/1),
            max_runs: 8
          ) do
      assert canonical(analyze(input(elements: e, links: l))) == expected
    end
  end

  test "reports its progress; the result does not depend on it" do
    test = self()
    in1 = input()
    report = fn done, total, unit -> send(test, {:progress, done, total, unit}) end

    nested = fn name ->
      fn done, total, unit -> send(test, {:nested, name, done, total, unit}) end
    end

    in2 = %{in1 | progress: report, nested: nested}
    assert canonical(analyze(in2)) == canonical(analyze(in1))
    assert_received {:progress, total, total, "sources"}
    assert_received {:nested, _source, scripts, scripts, "scripts"}
  end
end
