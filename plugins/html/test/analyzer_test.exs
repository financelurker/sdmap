# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapHtmlAnalyzer.Test.Thymeleaf do
  @moduledoc false
  # A stand-in for a dialect: recognizes a few `th:` attributes.
  @behaviour SdmapSdk.Dialect

  alias SdmapHtml.{Element, Tree}
  alias SdmapSdk.Dialect.{Address, Binding, Mark, Offer, Result, UiDiagnostic}

  @impl true
  def type, do: "thymeleaf"
  @impl true
  def sdk_version, do: "0.1.0"
  @impl true
  def language, do: "html"
  @impl true
  def prefixes, do: ["th:"]
  @impl true
  def validate_options(_), do: :ok

  @impl true
  def analyze(document, context) do
    elements = for %Element{} = e <- Tree.nodes(document.tree), do: e

    {:ok,
     %Result{
       addresses: addresses(elements),
       bindings: bindings(elements),
       marks: marks(elements),
       offers: offers(elements),
       diagnostics: diagnostics(elements),
       enrichments: enrichments(document, context)
     }}
  end

  defp addresses(elements) do
    for e <- elements, address = address(e), address != nil, do: address
  end

  defp address(e) do
    cond do
      e.name == "form" and Tree.attribute(e, "id") == "add-owner-form" ->
        %Address{
          node: e.id,
          technology: "http",
          address: "POST /owners/{}/edit",
          mode: :replaces,
          heuristic: true
        }

      Tree.attribute(e, "th:href") == "@{/owners/new}" ->
        %Address{node: e.id, technology: "http", address: "GET /owners/new/x"}

      true ->
        nil
    end
  end

  defp bindings(elements) do
    for e <- elements,
        v = Tree.attribute(e, "th:field"),
        v != nil,
        do: %Binding{node: e.id, kind: "field", name: String.trim(v, "*{}"), expression: v}
  end

  defp marks(elements) do
    for e <- elements, mark = mark(e), mark != nil, do: mark
  end

  defp mark(e) do
    cond do
      Tree.attribute(e, "th:text") != nil ->
        %Mark{node: e.id, label_key: "owner.save", conditional: true}

      e.name == "h2" ->
        %Mark{node: e.id, kind: "heading", label: "Heading"}

      true ->
        nil
    end
  end

  defp offers(elements) do
    for e <- elements,
        e.name == "h2",
        do: %Offer{node: e.id, technology: "web", namespace: "petclinic", address: "GET /x"}
  end

  defp diagnostics(elements) do
    for e <- elements,
        Tree.attribute(e, "th:replace") != nil,
        do: %UiDiagnostic{node: e.id, code: "unresolved_fragment", detail: "th:replace"}
  end

  defp enrichments(document, context) do
    template = Enum.find(context.elements, &(&1.type == "template" and &1.key =~ "findOwners"))

    if template && document.path =~ "findOwners",
      do: [SdmapSdk.Enrichment.new(template.id, attributes: %{"thymeleaf" => %{"ok" => true}})],
      else: []
  end
end

defmodule SdmapHtmlAnalyzer.Test.Failing do
  @moduledoc false
  @behaviour SdmapSdk.Dialect

  @impl true
  def type, do: "zz_failing"
  @impl true
  def sdk_version, do: "0.1.0"
  @impl true
  def language, do: "html"
  @impl true
  def prefixes, do: ["data-zz-"]
  @impl true
  def validate_options(_), do: :ok
  @impl true
  def analyze(_document, _context), do: raise("broken")
end

defmodule SdmapHtmlAnalyzer.Test.Claims do
  @moduledoc false
  # Claims `th:` as well, but does not apply.
  @behaviour SdmapSdk.Dialect

  @impl true
  def type, do: "zz_claims"
  @impl true
  def sdk_version, do: "0.1.0"
  @impl true
  def language, do: "html"
  @impl true
  def prefixes, do: ["th:", "hx-"]
  @impl true
  def validate_options(_), do: :ok
  @impl true
  def applies?(_context), do: false
  @impl true
  def analyze(_document, _context), do: {:ok, %SdmapSdk.Dialect.Result{}}
end

defmodule SdmapHtmlAnalyzer.Test.Fragments do
  @moduledoc false
  # A stand-in for a dialect with fragments: the layout is a fragment
  # document with a nested fragment, the edit form includes the layout
  # and a fragment that does not exist.
  @behaviour SdmapSdk.Dialect

  alias SdmapHtml.{Element, Tree}
  alias SdmapSdk.Diagnostic
  alias SdmapSdk.Dialect.{Fragment, Include, Result, UiDiagnostic}

  @impl true
  def type, do: "zfragments"
  @impl true
  def sdk_version, do: "0.1.0"
  @impl true
  def language, do: "html"
  @impl true
  def prefixes, do: []
  @impl true
  def validate_options(_), do: :ok

  @impl true
  def analyze(document, _context) do
    elements = for %Element{} = e <- Tree.nodes(document.tree), do: e
    first = fn name -> Enum.find(elements, &(&1.name == name)) end

    read =
      case document.read.(document.path) do
        {:ok, bytes} -> "read #{byte_size(bytes)} bytes"
        {:error, reason} -> "cannot read: #{inspect(reason)}"
      end

    warnings = [Diagnostic.warning(:read, read, %{"key" => document.key})]

    case document.key do
      "templates/fragments/layout.html" ->
        {:ok,
         %Result{
           fragments: [
             %Fragment{node: first.("html").id, name: "layout"},
             %Fragment{node: first.("nav").id, name: "nav"}
           ],
           fragment_document: true,
           warnings: warnings
         }}

      "templates/owners/createOrUpdateOwnerForm.html" ->
        {:ok,
         %Result{
           includes: [
             %Include{
               node: first.("html").id,
               document: "templates/fragments/layout.html",
               fragment: "layout"
             },
             %Include{
               node: first.("h2").id,
               document: "templates/fragments/missing.html",
               fragment: "x",
               mode: :insert,
               conditional: true
             }
           ],
           warnings: warnings
         }}

      "templates/owners/ownerDetails.html" ->
        edit = Enum.find(elements, &(Tree.attribute(&1, "class") == "btn"))

        {:ok,
         %Result{
           diagnostics: [%UiDiagnostic{node: edit.id, code: "unresolved_address", detail: "x"}],
           warnings: warnings
         }}

      _ ->
        {:ok, %Result{warnings: warnings}}
    end
  end
end

defmodule SdmapHtmlAnalyzer.Test.Information do
  @moduledoc false
  # A stand-in for an integration dialect: the edit form carries the owner
  # and its field edits the telephone; the details heading shows a field of
  # a class that is not in the map; the link to a new pet gets the address
  # that the markup could not resolve.
  @behaviour SdmapSdk.Dialect

  alias SdmapHtml.{Element, Tree}
  alias SdmapSdk.Dialect.{Address, Carries, Presents, Result}

  @impl true
  def type, do: "information"
  @impl true
  def sdk_version, do: "0.1.0"
  @impl true
  def language, do: "html"
  @impl true
  def prefixes, do: []
  @impl true
  def validate_options(_), do: :ok

  @impl true
  def analyze(document, context) do
    elements = for %Element{} = e <- Tree.nodes(document.tree), do: e
    by = fn name, value -> Enum.find(elements, &(Tree.attribute(&1, name) == value)) end
    owner = Enum.find(context.elements, &(&1.key == "org.example.Owner"))

    case document.key do
      "templates/owners/createOrUpdateOwnerForm.html" ->
        form = by.("id", "add-owner-form")
        phone = by.("id", "telephone")

        {:ok,
         %Result{
           addresses: [
             %Address{
               node: form.id,
               technology: "http",
               namespace: "petclinic",
               address: "POST /owners/{}/edit",
               mode: :replaces,
               heuristic: true
             }
           ],
           carries: [
             %Carries{node: form.id, target: owner.id, input: ["telephone"], name: "owner"}
           ],
           presents: [
             %Presents{node: phone.id, target: owner.id, edits: ["telephone"], heuristic: true},
             %Presents{node: phone.id, target: owner.id, errors: ["telephone"], heuristic: true}
           ]
         }}

      "templates/p.html" ->
        form = Enum.find(elements, &(&1.name == "form"))
        {:ok, %Result{carries: [%Carries{node: form.id, target: owner.id, input: ["q"]}]}}

      "templates/owners/ownerDetails.html" ->
        link = by.("href", "pets/new")
        top = by.("id", "top")

        {:ok,
         %Result{
           addresses: [
             %Address{
               node: link.id,
               technology: "http",
               namespace: "petclinic",
               address: "GET /owners/{}/pets/new",
               mode: :replaces,
               heuristic: true
             }
           ],
           presents: [
             %Presents{node: top.id, target: owner.id, shows: ["firstName"]},
             %Presents{node: top.id, target: String.duplicate("f", 64), shows: ["x"]}
           ]
         }}

      _ ->
        {:ok, %Result{}}
    end
  end
end

defmodule SdmapHtmlAnalyzer.Test.Hints do
  @moduledoc false
  # Reads `x-get` as an htmx-like request with hints; `x-load` requests
  # only, without an offer.
  @behaviour SdmapSdk.Dialect
  alias SdmapSdk.Dialect.{Address, Offer, Result}

  @impl true
  def type, do: "hints"
  @impl true
  def sdk_version, do: "0.1.0"
  @impl true
  def language, do: "html"
  @impl true
  def prefixes, do: ["x-"]
  @impl true
  def validate_options(_), do: :ok

  @impl true
  def analyze(document, _context) do
    nodes = SdmapHtml.Tree.nodes(document.tree)

    addresses =
      for %SdmapHtml.Element{} = el <- nodes,
          {name, offer?} <- [{"x-get", true}, {"x-load", false}],
          path = SdmapHtml.Tree.attribute(el, name),
          do: %Address{
            node: el.id,
            technology: "http",
            address: "GET " <> path,
            mode: :replaces,
            offer: offer?,
            hints: %{"event" => "click", "target" => "#out", "swap" => "outerHTML", "x" => "y"}
          }

    offers =
      for %SdmapHtml.Element{} = el <- nodes,
          f = SdmapHtml.Tree.attribute(el, "x-call"),
          do: %Offer{
            node: el.id,
            technology: "web",
            namespace: "petclinic",
            address: SdmapSdk.Ui.script_address(f),
            hints: %{"event" => "change"}
          }

    {:ok, %Result{addresses: addresses, offers: offers}}
  end
end

defmodule SdmapHtmlAnalyzer.Test.Labels do
  @moduledoc false
  # Gives `y-key` as a message key without text, and marks the text of
  # `y-dynamic` nodes as built at run time.
  @behaviour SdmapSdk.Dialect
  alias SdmapSdk.Dialect.{Mark, Result}

  @impl true
  def type, do: "labels"
  @impl true
  def sdk_version, do: "0.1.0"
  @impl true
  def language, do: "html"
  @impl true
  def prefixes, do: ["y-"]
  @impl true
  def validate_options(_), do: :ok
  @impl true
  def self_closing?(key, _context), do: String.starts_with?(key, "templates/")

  @impl true
  def analyze(document, _context) do
    marks =
      for %SdmapHtml.Element{} = el <- SdmapHtml.Tree.nodes(document.tree),
          {key, dynamic} =
            {SdmapHtml.Tree.attribute(el, "y-key"), SdmapHtml.Tree.attribute?(el, "y-dynamic")},
          key != nil or dynamic,
          do: %Mark{node: el.id, label_key: key, dynamic_text: if(dynamic, do: true)}

    {:ok, %Result{marks: marks}}
  end
end

defmodule SdmapHtmlAnalyzer.Test.Copies do
  @moduledoc false
  # Copies the first link of `parts/x.frag` into each element with
  # `y-copy`, as a template engine's expansion would, reports a limit at
  # `y-limit` and gives the label of `y-label`.
  @behaviour SdmapSdk.Dialect
  alias SdmapHtml.{Element, Tree}
  alias SdmapSdk.Dialect.{Mark, Result, UiDiagnostic}

  @path "BOOT-INF/classes/parts/x.frag"

  @impl true
  def type, do: "copies"
  @impl true
  def sdk_version, do: "0.1.0"
  @impl true
  def language, do: "html"
  @impl true
  def prefixes, do: ["y-"]
  @impl true
  def validate_options(_), do: :ok

  @impl true
  def expand(document, _context) do
    {:ok, part} = SdmapHtml.parse(elem(document.read.(@path), 1))
    copy = part |> Tree.elements("a") |> hd() |> from_file()

    tree =
      Tree.renumber(%{document.tree | children: Enum.map(document.tree.children, &put(&1, copy))})

    limited =
      for %Element{} = e <- Tree.nodes(tree),
          Tree.attribute?(e, "y-limit"),
          do: %UiDiagnostic{node: e.id, code: "limit_exceeded", line: e.line, column: e.column}

    {:ok, tree, limited}
  end

  @impl true
  def analyze(document, _context) do
    marks =
      for %Element{} = e <- Tree.nodes(document.tree),
          label = Tree.attribute(e, "y-label"),
          do: %Mark{node: e.id, label: label}

    {:ok, %Result{marks: marks}}
  end

  defp put(%Element{} = e, copy) do
    children = Enum.map(e.children, &put(&1, copy))
    if Tree.attribute?(e, "y-copy"), do: %{e | children: [copy]}, else: %{e | children: children}
  end

  defp put(node, _copy), do: node

  defp from_file(%Element{} = e),
    do: %{e | origin: @path, children: Enum.map(e.children, &from_file/1)}

  defp from_file(node), do: node
end

defmodule SdmapHtmlAnalyzer.AnalyzerTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  import SdmapHtmlAnalyzer.TestHelper

  alias SdmapHtmlAnalyzer.Analyzer
  alias SdmapHtmlAnalyzer.Test.{Claims, Failing, Fragments, Information, Thymeleaf}
  alias SdmapSdk.{Element, Link, Ui}
  alias SdmapSpec.{CanonicalJson, Contract}

  doctest SdmapHtmlAnalyzer
  doctest SdmapHtmlAnalyzer.Glob

  @golden Path.expand("golden/petclinic.jsonl", __DIR__)
  @golden_dialects Path.expand("golden/petclinic-dialects.jsonl", __DIR__)
  @classes "BOOT-INF/classes/"
  @edit "templates/owners/createOrUpdateOwnerForm.html"
  @details "templates/owners/ownerDetails.html"
  @layout "templates/fragments/layout.html"

  # The contribution in a canonical, diff-friendly form: one JSON value per
  # line, elements by id, links by from, type and to, enrichments, then
  # diagnostics.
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

  defp analyze(input) do
    {:ok, c} = Analyzer.analyze(input)
    c
  end

  defp by_key(c), do: Map.new(c.elements, &{&1.key, &1})

  defp linked(c, type, from) do
    keys = Map.new(c.elements ++ input().elements, &{&1.id, &1.key})
    for l <- c.links, l.type == type, l.from == from.id, do: keys[l.to]
  end

  defp golden(path, actual) do
    if System.get_env("SDMAP_UPDATE_GOLDEN") == "1", do: File.write!(path, actual)

    assert actual == File.read!(path),
           "golden file differs; run with SDMAP_UPDATE_GOLDEN=1 to update it and review the diff"
  end

  defp dialects, do: [{Thymeleaf, %{}}, {Failing, %{}}, {Claims, %{}}]

  # The map of the input and the contribution, as SDMap would write it.
  defp map_document(input, c) do
    enriched =
      Enum.reduce(c.enrichments, Map.new(input.elements, &{&1.id, &1}), fn en, acc ->
        Map.update!(acc, en.element, fn e ->
          %{
            e
            | layers: Enum.sort(e.layers ++ en.layers),
              attributes: Map.merge(e.attributes, en.attributes)
          }
        end)
      end)

    elements = Map.values(enriched) ++ c.elements

    %{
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
      "elements" => elements |> Enum.sort_by(& &1.id) |> Enum.map(&Element.to_json/1),
      "links" =>
        (input.links ++ c.links) |> Enum.sort_by(&Link.sort_key/1) |> Enum.map(&Link.to_json/1)
    }
  end

  describe "the pet clinic" do
    test "matches the golden files, without and with dialects" do
      golden(@golden, canonical(analyze(input())))
      golden(@golden_dialects, canonical(analyze(input(dialects: dialects()))))
    end

    test "makes a map that the specification accepts" do
      for opts <- [[], [dialects: dialects()]] do
        input = input(opts)
        assert SdmapSpec.validate(:map, map_document(input, analyze(input))) == :ok
      end
    end

    test "is the same when built twice" do
      assert canonical(analyze(input(dialects: dialects()))) ==
               canonical(analyze(input(dialects: dialects())))
    end

    test "has a screen per document, which represents its template, without WebJars" do
      c = analyze(input())
      screens = for e <- c.elements, e.type == "screen", do: e.key

      assert Enum.sort(screens) == [
               "static/index.html",
               @layout,
               @edit,
               "templates/owners/findOwners.html",
               @details
             ]

      layout = by_key(c)[@layout]
      assert layout.attributes["ui"]["label"] == "PetClinic :: a Spring Framework demonstration"
      assert layout.attributes["ui"]["location"] == Ui.location(@classes <> @layout, 1, 1)
      assert layout.layers == ["ui"]
      assert linked(c, "represents", layout) == [@layout]
      assert linked(c, "represents", by_key(c)["static/index.html"]) == ["static/index.html"]
    end

    test "nests areas and elements with local names and source orders" do
      keys = by_key(analyze(input()))
      form = keys[@edit <> " > form add-owner-form"]
      assert form.type == "area"
      assert form.parent == keys[@edit].id
      assert form.attributes["ui"]["kind"] == "form"

      children =
        for e <- Map.values(keys), e.parent == form.id, into: %{} do
          {String.replace_prefix(e.key, form.key <> " > ", ""),
           {e.attributes["ui"]["kind"], e.attributes["ui"]["source_order"],
            e.attributes["ui"]["label"]}}
        end

      assert children == %{
               "field firstName" => {"field", 0, "First Name"},
               "field telephone" => {"field", 1, "Telephone"},
               "select city" => {"select", 2, nil},
               "field notes" => {"field", 3, nil},
               "checkbox newsletter" => {"checkbox", 4, nil},
               "radio contact" => {"radio", 5, nil},
               "button Add Owner" => {"button", 6, "Add Owner"},
               "button Help" => {"button", 7, "Help"},
               "button Reset" => {"button", 8, "Reset"}
             }

      assert keys["static/index.html > dialog about > form 1 > button Send"].type == "ui_element"
      assert keys["#{@layout} > navigation 1 > link Find owners"]
      assert keys["#{@details} > menu 1 > button Save as PDF"]
      assert keys["#{@details} > form delete > button Archive too"]
    end

    test "never records the values of fields" do
      text = canonical(analyze(input()))
      refute text =~ "George"
      refute text =~ "s3cr3tvalue"
    end
  end

  describe "offers and requests" do
    test "links and forms offer web interactions and request the http operations" do
      c = analyze(input())
      keys = by_key(c)

      find = keys["#{@layout} > navigation 1 > link Find owners"]
      assert linked(c, "offers", find) == ["web petclinic GET /owners/find"]
      assert linked(c, "requests", find) == ["http petclinic GET /owners/find"]

      # The operation that spring found is linked, not changed.
      refute Map.has_key?(keys, "http petclinic GET /owners/find")
      assert c.enrichments == []

      search =
        keys["templates/owners/findOwners.html > form search-owner-form > button Find Owner"]

      assert linked(c, "offers", search) == ["web petclinic GET /owners"]

      interaction = keys["web petclinic GET /owners"]
      assert interaction.type == "interaction"
      assert interaction.layers == ["ui"]

      assert interaction.attributes["contract"] ==
               Contract.attribute("interaction", "web", "petclinic", "GET /owners")

      operation = keys["http petclinic GET /owners"]
      assert operation.attributes["http"] == %{"method" => "GET", "path" => "/owners"}
    end

    test "a hidden _method, formaction and formmethod change the request" do
      c = analyze(input())
      keys = by_key(c)
      form = "#{@details} > form delete"

      assert linked(c, "offers", keys[form <> " > button Delete owner"]) ==
               ["web petclinic DELETE /owners/1"]

      assert linked(c, "offers", keys[form <> " > button Archive"]) ==
               ["web petclinic DELETE /owners/1/archive"]

      assert linked(c, "offers", keys[form <> " > button Archive too"]) ==
               ["web petclinic DELETE /owners/1/archive"]

      # A dialog form sends nothing; a button outside a form neither.
      assert linked(c, "offers", keys["#{@details} > form 2 > button Close"]) == []
      assert linked(c, "offers", keys["#{@details} > button Save"]) == []
    end

    test "other hosts are requested only; fragments and other schemes send nothing" do
      c = analyze(input())
      keys = by_key(c)

      help = keys["#{@details} > link Help"]
      assert linked(c, "offers", help) == []
      assert linked(c, "requests", help) == ["http www.example.org GET /help/owners"]

      for name <- ["Top", "Mail", "Print"] do
        link = keys["#{@details} > link #{name}"]
        assert linked(c, "offers", link) == [] and linked(c, "requests", link) == []
      end

      edit = keys["#{@details} > link Edit Owner"]
      assert linked(c, "offers", edit) == ["web petclinic GET /owners/1/edit"]
    end

    test "without exposed operations, the namespace is unknown" do
      c = analyze(input(links: []))
      keys = by_key(c)
      find = keys["#{@layout} > navigation 1 > link Find owners"]
      assert linked(c, "offers", find) == ["web - GET /owners/find"]
      assert linked(c, "requests", find) == ["http - GET /owners/find"]
    end

    test "each namespace of the application gets an offer" do
      elements = input().elements

      [method | _] = for e <- elements, e.type == "function", do: e
      artifact = Enum.find(elements, &(&1.type == "artifact"))

      other =
        Element.new("operation", "app", Contract.key("http", "clinic-eu", "GET /owners/find"),
          parent: artifact.id,
          attributes: %{
            "contract" => Contract.attribute("call", "http", "clinic-eu", "GET /owners/find")
          }
        )

      elements = elements ++ [other]

      c =
        analyze(
          input(
            elements: elements,
            links: links(elements) ++ [Link.new("exposes", method.id, other.id)]
          )
        )

      find = by_key(c)["#{@layout} > navigation 1 > link Find owners"]

      assert linked(c, "offers", find) ==
               ["web clinic-eu GET /owners/find", "web petclinic GET /owners/find"]
    end
  end

  describe "embedded code" do
    test "is marked with its place in the file, never copied" do
      [{_, layout_bytes}] = Enum.filter(files(), &(elem(&1, 0) == @layout))
      c = analyze(input())
      keys = by_key(c)

      code = keys[@layout].attributes["embedded_code"]

      assert Enum.map(code, &{&1["kind"], &1["language"], &1["src"]}) == [
               {"external_style", "css", "/resources/css/petclinic.css"},
               {"external_style", "css", "https://cdn.example.com/bootstrap.min.css"},
               {"style", "css", nil},
               {"external_script", "js", "https://cdn.example.com/lib.js"},
               {"script", "js", nil}
             ]

      style = Enum.find(code, &(&1["kind"] == "style"))

      assert binary_part(layout_bytes, style["offset"], style["length"]) ==
               ".navbar { margin: 0 }"

      error = keys["#{@layout} > navigation 1 > link Error"]

      assert [%{"kind" => "handler", "attribute" => "onclick"} = handler] =
               error.attributes["embedded_code"]

      assert binary_part(layout_bytes, handler["offset"], handler["length"]) ==
               "return confirm('Sure?')"

      line = layout_bytes |> String.split("\n") |> Enum.at(handler["line"] - 1)

      assert String.slice(line, handler["column"] - 1, 23) == "return confirm('Sure?')"

      print = keys["#{@details} > link Print"]
      assert [%{"kind" => "handler", "attribute" => "href"}] = print.attributes["embedded_code"]

      notes = keys["#{@edit} > form add-owner-form > field notes"]

      assert [%{"kind" => "style_attribute", "attribute" => "style", "language" => "css"}] =
               notes.attributes["embedded_code"]

      refute canonical(c) =~ "confirm"
      refute canonical(c) =~ "margin"
    end

    test "causes diagnostics at the screen or area" do
      keys = by_key(analyze(input()))
      diagnostics = keys[@layout].attributes["diagnostics"]
      codes = Enum.frequencies_by(diagnostics, & &1["code"])

      assert codes == %{
               "external_resource" => 2,
               "script_not_analyzed" => 2,
               "style_not_analyzed" => 3
             }

      assert Enum.all?(
               diagnostics,
               &(&1["analyzer"] == "html" and &1["path"] == @classes <> @layout)
             )

      nav = keys["#{@layout} > navigation 1"]

      assert [%{"code" => "script_not_analyzed", "detail" => "onclick"}] =
               nav.attributes["diagnostics"]
    end
  end

  describe "event handlers" do
    test "an element with a handler of a human event is a UI element" do
      page = """
      <html><body onload="init()"><div id="row" onclick="pick(1)">Row</div>
      <span onmouseover="hint()">Hover</span><img onkeydown="go()"></body></html>
      """

      c = analyze(page_input(page))
      keys = by_key(c)
      assert keys["templates/p.html > element row"].attributes["ui"]["kind"] == "element"
      assert keys["templates/p.html > element 2"].attributes["ui"]["kind"] == "element"
      refute Enum.any?(c.elements, &String.contains?(&1.key, "Hover"))
      assert keys["templates/p.html"].attributes["embedded_code"] |> length() == 2
    end

    test "hints of dialects are attributes of the offers; a request without offer is requested only" do
      page = """
      <button id="a" x-get="/owners/find">A</button><div id="b" x-load="/owners/find">B</div>
      <select id="c" x-call="app.pick"></select>
      """

      c = analyze(page_input(page, dialects: [{SdmapHtmlAnalyzer.Test.Hints, %{}}]))
      keys = by_key(c)
      ids = Map.new(c.elements ++ input().elements, &{&1.id, &1})
      a = keys["templates/p.html > button a"]
      b = keys["templates/p.html > element b"]
      sel = keys["templates/p.html > select c"]

      assert [%Link{attributes: attributes}] =
               for(l <- c.links, l.type == "offers", l.from == a.id, do: l)

      assert attributes == %{"event" => "click", "target" => "#out", "swap" => "outerHTML"}

      assert for(l <- c.links, l.from == b.id, do: {l.type, ids[l.to].name}) == [
               {"requests", "GET /owners/find"}
             ]

      assert [%Link{attributes: %{"event" => "change"}} = offer] =
               for(l <- c.links, l.type == "offers", l.from == sel.id, do: l)

      assert ids[offer.to].key == Contract.key("web", "petclinic", "script app.pick")
      assert SdmapSpec.validate(:map, map_document(page_input(page), c)) == :ok
    end

    test "a key without text stays a key; a dynamic text is no label" do
      page = """
      <a id="a" href="/a" y-key="owners.search"></a>
      <a id="b" href="/b" y-key="owners.next">Next</a>
      <a id="c" href="/c" y-dynamic>[[${i}]]</a>
      """

      c = analyze(page_input(page, dialects: [{SdmapHtmlAnalyzer.Test.Labels, %{}}]))

      ui = fn key ->
        c |> by_key() |> Map.fetch!(key) |> get_in([Access.key(:attributes), "ui"])
      end

      # The key is no text: the map keeps it apart, outputs may show it.
      assert %{"label_key" => "owners.search"} = a = ui.("templates/p.html > link a")
      refute Map.has_key?(a, "label")
      assert ui.("templates/p.html > link b")["label"] == "Next"
      refute Map.has_key?(ui.("templates/p.html > link c"), "label")
    end

    test "script code is left to the js analyzer of the build" do
      without = by_key(analyze(input()))
      with_js = by_key(analyze(input(analyzers: ["html", "js"])))

      codes = fn keys ->
        keys[@layout].attributes["diagnostics"] |> Enum.map(& &1["code"]) |> Enum.frequencies()
      end

      assert codes.(without)["script_not_analyzed"] == 2
      assert codes.(with_js) == %{"external_resource" => 2, "style_not_analyzed" => 3}
      refute Map.has_key?(with_js["#{@layout} > navigation 1"].attributes, "diagnostics")

      # The code is still marked.
      assert with_js[@layout].attributes["embedded_code"] ==
               without[@layout].attributes["embedded_code"]

      # A css analyzer would take the styles.
      assert codes.(by_key(analyze(input(analyzers: ["css", "js"])))) == %{
               "external_resource" => 2
             }
    end
  end

  describe "diagnostics" do
    test "a form without action and relative URLs are unresolved addresses" do
      keys = by_key(analyze(input()))

      assert [%{"code" => "unresolved_address"} = d] =
               keys[@edit <> " > form add-owner-form"].attributes["diagnostics"]
               |> Enum.filter(&(&1["code"] == "unresolved_address"))

      refute Map.has_key?(d, "detail")

      assert [%{"detail" => "pets/new"}] =
               keys[@details].attributes["diagnostics"]
               |> Enum.filter(&(&1["code"] == "unresolved_address"))

      assert [%{"detail" => "welcome"}] =
               keys["static/index.html > toolbar 1"].attributes["diagnostics"]
               |> Enum.filter(&(&1["code"] == "unresolved_address"))
    end

    test "what a dialect's expansion copies in is located in its file" do
      part = ~s(\n\n<a href="/x"><i></i><span y-label="Home">T</span><b y-limit>!</b></a>)
      files = [{"templates/p.html", ~s(<nav><p y-copy></p></nav>)}, {"parts/x.frag", part}]
      c = analyze(input(files: files, dialects: [{SdmapHtmlAnalyzer.Test.Copies, %{}}]))

      assert [link] =
               for(e <- c.elements, e.attributes["ui"]["kind"] == "link", do: e.attributes["ui"])

      assert link["label"] == "Home!"

      assert link["location"] == %{
               "path" => "BOOT-INF/classes/parts/x.frag",
               "line" => 3,
               "column" => 1
             }

      assert [%{"code" => "limit_exceeded", "path" => "BOOT-INF/classes/parts/x.frag"}] =
               by_key(c)["templates/p.html > navigation 1"].attributes["diagnostics"]
    end

    test "a template that a dialect reads so is parsed with /> closing every element" do
      page = ~s(<span y-key="x"/><a id="b" href="/b">B</a>)

      malformed = fn c ->
        for d <- by_key(c)["templates/p.html"].attributes["diagnostics"] || [],
            d["code"] == "malformed_markup",
            do: d["detail"]
      end

      c = analyze(page_input(page, dialects: [{SdmapHtmlAnalyzer.Test.Labels, %{}}]))
      assert malformed.(c) == []
      assert by_key(c)["templates/p.html > link b"]

      assert "non_void_html_element_start_tag_with_trailing_solidus" in malformed.(
               analyze(page_input(page))
             )
    end

    test "parser diagnostics are malformed markup with their code as detail" do
      keys = by_key(analyze(input()))

      malformed =
        for d <- keys["static/index.html"].attributes["diagnostics"],
            d["code"] == "malformed_markup",
            do: d["detail"]

      assert "unclosed_element" in malformed
    end

    test "limits are reported as limit_exceeded" do
      deep =
        String.duplicate("<div>", 600) <>
          "<a href=\"/deep\">Deep</a>" <> String.duplicate("</div>", 600)

      huge = String.duplicate("a", 8 * 1024 * 1024 + 1)
      files = [{"static/deep.html", deep}, {"static/huge.html", huge}]
      keys = by_key(analyze(input(files: files)))

      assert [%{"code" => "limit_exceeded", "detail" => "depth_limit_exceeded"}] =
               Enum.filter(
                 keys["static/deep.html"].attributes["diagnostics"],
                 &(&1["code"] == "limit_exceeded")
               )

      assert [%{"code" => "limit_exceeded", "detail" => "input_too_large"}] =
               keys["static/huge.html"].attributes["diagnostics"]

      # At the depth limit, the text of the link is added beside it.
      assert keys["static/deep.html > link 1"]
    end

    test "the label of a field around it leaves out the field's own text" do
      page =
        ~s(<label>behaviours show <select id="mode"><option>activity</option>) <>
          ~s(<option>sequence</option></select></label><label for="q">Find <input id="q"></label>)

      keys = by_key(analyze(page_input(page)))
      assert keys["templates/p.html > select mode"].attributes["ui"]["label"] == "behaviours show"
      assert keys["templates/p.html > field q"].attributes["ui"]["label"] == "Find"
    end

    test "a text with bytes that could not be decoded is no label" do
      page =
        "<html><head><meta charset=\"iso-8859-2\"><title>Lekarze \xB3\xF3d\xBF</title></head>" <>
          "<body><a href=\"/vets\">Wr\xF3\xE6</a></body></html>"

      keys = by_key(analyze(input(files: [{"static/legacy.html", page}])))
      screen = keys["static/legacy.html"]

      assert screen.name == "static/legacy.html"
      refute screen.attributes["ui"]["label"]
      assert "unsupported_encoding" in Enum.map(screen.attributes["diagnostics"], & &1["detail"])
      assert keys["static/legacy.html > link 1"].name == "link 1"
    end
  end

  describe "dialects" do
    test "replace and add requests, name, mark and diagnose nodes, and enrich" do
      c = analyze(input(dialects: dialects()))
      keys = by_key(c)
      form = keys[@edit <> " > form add-owner-form"]

      # The form's own address, from the dialect: no unresolved address.
      refute Enum.any?(
               form.attributes["diagnostics"] || [],
               &(&1["code"] == "unresolved_address")
             )

      # The message key names it, not the text it stands for.
      save = keys[form.key <> " > button owner.save"]
      assert linked(c, "offers", save) == ["web petclinic POST /owners/{}/edit"]
      assert linked(c, "requests", save) == ["http petclinic POST /owners/{}/edit"]
      assert Enum.all?(c.links, &(&1.from != save.id or &1.attributes == %{"heuristic" => true}))
      assert save.attributes["ui"]["label_key"] == "owner.save"
      assert save.attributes["ui"]["conditional"] == true

      # A field binding names the field.
      assert keys["templates/owners/findOwners.html > form search-owner-form > field lastName"]

      # An address the dialect adds.
      add = keys["templates/owners/findOwners.html > link Add Owner"]

      assert linked(c, "offers", add) == [
               "web petclinic GET /owners/new",
               "web petclinic GET /owners/new/x"
             ]

      # A node the dialect marks as an element of its own, with an offer.
      heading = keys["#{@details} > heading top"]
      assert heading.attributes["ui"]["kind"] == "heading"
      assert heading.attributes["ui"]["label"] == "Heading"
      assert linked(c, "offers", heading) == ["web petclinic GET /x"]

      # Diagnostics of the dialect, with its type.
      assert Enum.any?(
               keys["templates/owners/findOwners.html"].attributes["diagnostics"],
               &(&1["code"] == "unresolved_fragment" and &1["analyzer"] == "thymeleaf")
             )

      assert [%{attributes: %{"thymeleaf" => %{"ok" => true}}}] = c.enrichments
    end

    test "a failing dialect is reported and its attributes are unknown" do
      c = analyze(input(dialects: dialects()))
      codes = c.diagnostics |> Enum.map(& &1.code) |> Enum.frequencies()
      assert codes[:dialect_failed] == 5
      assert codes[:dialect_prefix_conflict] == 1

      unknown =
        for e <- c.elements,
            d <- e.attributes["diagnostics"] || [],
            d["code"] == "unknown_dialect_attribute",
            do: {e.key, d["detail"]}

      assert unknown == [{"#{@layout} > navigation 1", "data-zz-track"}]
      # `th:` belongs to thymeleaf, which ran; `hx-` to a dialect that did not apply.
      refute Enum.any?(unknown, fn {_, name} -> String.starts_with?(name, "th:") end)
    end

    test "a dialect prepares once for all pages" do
      defmodule Preparing do
        @moduledoc false
        @behaviour SdmapSdk.Dialect
        def type, do: "preparing"
        def sdk_version, do: "0.1.0"
        def language, do: "html"
        def prefixes, do: []
        def validate_options(_), do: :ok
        def prepare(context), do: send(self(), {:prepared, length(context.elements)})

        def analyze(_, context),
          do: {:ok, send(self(), {:page, context.prepared}) && %SdmapSdk.Dialect.Result{}}
      end

      input = input(dialects: [{Preparing, %{}}])
      prepared = {:prepared, length(input.elements)}
      analyze(input)
      assert_received ^prepared
      refute_received {:prepared, _}
      for _ <- 1..2, do: assert_received({:page, ^prepared})
    end

    test "dialects of other languages are not run" do
      defmodule Js do
        @moduledoc false
        @behaviour SdmapSdk.Dialect
        def type, do: "react"
        def sdk_version, do: "0.1.0"
        def language, do: "js"
        def prefixes, do: []
        def validate_options(_), do: :ok
        def analyze(_, _), do: raise("never")
      end

      assert canonical(analyze(input(dialects: [{Js, %{}}]))) == canonical(analyze(input()))
    end
  end

  describe "information" do
    setup do
      owner = Element.new("unit", "app", "org.example.Owner", name: "Owner")
      input = input(dialects: [{Information, %{}}], elements: elements() ++ [owner])
      %{input: input, c: analyze(input), owner: owner}
    end

    test "a form's interactions carry what the dialect says, its fields present it",
         %{c: c, owner: owner} do
      keys = by_key(c)
      form = keys[@edit <> " > form add-owner-form"]
      submit = Enum.find(c.elements, &(&1.parent == form.id and &1.name == "Add Owner"))
      [interaction] = for l <- c.links, l.type == "offers", l.from == submit.id, do: l.to

      assert [carries] = for(l <- c.links, l.type == "carries", do: l)
      assert {carries.from, carries.to} == {interaction, owner.id}
      assert carries.attributes == %{"input" => ["telephone"], "name" => "owner"}

      field = keys[form.key <> " > field telephone"]

      assert [presents] =
               for(l <- c.links, l.type == "presents", l.from == field.id, do: l)

      assert presents.to == owner.id

      assert presents.attributes == %{
               "edits" => ["telephone"],
               "errors" => ["telephone"],
               "heuristic" => true
             }
    end

    test "of a form, only what sends it carries its fields", %{owner: owner} do
      page = """
      <form action="/owners" method="get">
        <input name="q"><button id="find">Find</button><button id="clear" type="button">Clear</button>
        <a id="add" href="/owners/new">Add</a>
      </form>
      """

      files = [{"templates/p.html", page}]
      dialects = [{Information, %{}}]
      c = analyze(page_input(page, dialects: dialects, elements: elements(files) ++ [owner]))
      ids = Map.new(c.elements, &{&1.id, &1.key})
      carried = for l <- c.links, l.type == "carries", do: ids[l.from]

      assert carried == ["web petclinic GET /owners"]
    end

    test "a node that is no element presents through what holds it; unknown classes are left out",
         %{c: c, owner: owner} do
      screen = by_key(c)[@details]

      assert [%{from: from, to: to, attributes: %{"shows" => ["firstName"]}}] =
               for(l <- c.links, l.type == "presents", l.from == screen.id, do: l)

      assert {from, to} == {screen.id, owner.id}
    end

    test "a replaced address is no unresolved address", %{c: c} do
      keys = by_key(c)
      form = keys[@edit <> " > form add-owner-form"]

      refute Enum.any?(
               form.attributes["diagnostics"] || [],
               &(&1["code"] == "unresolved_address")
             )

      refute Enum.any?(
               keys[@details].attributes["diagnostics"] || [],
               &(&1["code"] == "unresolved_address")
             )

      add = keys[@details <> " > link Add New Pet"]
      assert linked(c, "requests", add) == ["http petclinic GET /owners/{}/pets/new"]
    end

    test "the map is valid and the same in any order", %{input: input, c: c, owner: owner} do
      assert SdmapSpec.validate(:map, map_document(input, c)) == :ok

      reversed =
        input(
          dialects: [{Information, %{}}],
          elements: Enum.reverse(elements() ++ [owner]),
          jar: jar(Enum.reverse(files()))
        )

      assert canonical(analyze(reversed)) == canonical(c)
    end
  end

  describe "fragments" do
    setup do
      input = input(dialects: [{Fragments, %{}}])
      %{input: input, c: analyze(input)}
    end

    test "a fragment document is no screen; its fragments are shared areas", %{c: c} do
      keys = by_key(c)
      refute Map.has_key?(keys, @layout)

      layout = keys[@layout <> " > layout"]
      nav = keys[@layout <> " > nav"]
      artifact = Enum.find(input().elements, &(&1.type == "artifact"))

      assert layout.type == "area" and nav.type == "area"
      assert layout.parent == artifact.id and nav.parent == artifact.id
      assert layout.attributes["ui"]["kind"] == "fragment"
      assert nav.attributes["ui"]["kind"] == "navigation"
      refute Map.has_key?(nav.attributes["ui"], "source_order")

      # The nested fragment is shown where it is defined; its links are its own.
      assert linked(c, "includes", layout) == [@layout <> " > nav"]
      assert Enum.any?(c.elements, &(&1.parent == nav.id and &1.type == "ui_element"))

      # What the document as a whole holds is recorded at its first
      # fragment; each fragment represents the file.
      assert layout.attributes["embedded_code"] != []
      assert linked(c, "represents", layout) == [@layout]
      assert linked(c, "represents", nav) == [@layout]
    end

    test "includes link the screen to the shared area or are reported", %{c: c} do
      edit = by_key(c)[@edit]
      assert linked(c, "includes", edit) == [@layout <> " > layout"]

      include = Enum.find(c.links, &(&1.type == "includes" and &1.from == edit.id))
      assert include.attributes == %{}

      assert [d] =
               for(d <- edit.attributes["diagnostics"], d["code"] == "unresolved_fragment", do: d)

      assert d["detail"] == "templates/fragments/missing.html :: x"
      assert d["analyzer"] == "html"
    end

    test "a node whose address a dialect cannot resolve sends none from the markup", %{c: c} do
      edit = by_key(c)[@details <> " > link Edit Owner"]
      assert linked(c, "offers", edit) == []
      assert linked(c, "requests", edit) == []
    end

    test "dialects read files of the artifact through the document", %{c: c} do
      reads = for d <- c.diagnostics, d.code == :read, do: {d.location["key"], d.message}
      assert {@edit, "read " <> _} = List.keyfind(reads, @edit, 0)
    end

    test "the map is valid and the same in any order", %{input: input, c: c} do
      assert SdmapSpec.validate(:map, map_document(input, c)) == :ok

      reversed = input(dialects: [{Fragments, %{}}], jar: jar(Enum.reverse(files())))
      assert canonical(analyze(reversed)) == canonical(c)
    end
  end

  describe "options" do
    test "exclude replaces the default" do
      c = analyze(input(options: %{"exclude" => ["static/**", "templates/*/find*.html"]}))
      screens = for e <- c.elements, e.type == "screen", into: MapSet.new(), do: e.key
      assert MapSet.member?(screens, "static/webjars/demo/demo.html") == false
      refute MapSet.member?(screens, "static/index.html")
      refute MapSet.member?(screens, "templates/owners/findOwners.html")
      assert MapSet.member?(screens, @edit)

      c = analyze(input(options: %{"exclude" => []}))
      assert by_key(c)["static/webjars/demo/demo.html"]
    end

    test "are validated with pointers" do
      assert Analyzer.validate_options(%{"exclude" => ["**/vendor/**"]}) == :ok

      assert {:error, errors} =
               Analyzer.validate_options(%{
                 "exclude" => ["ok/**", "../x", 3],
                 "colour" => 1,
                 "max_ratio" => 0
               })

      assert Enum.map(errors, &elem(&1, 0)) == [
               "/colour",
               "/exclude/1",
               "/exclude/2",
               "/max_ratio"
             ]

      assert {:error, [{"/exclude", _}]} = Analyzer.validate_options(%{"exclude" => "x"})
    end
  end

  test "applies to an artifact with HTML files" do
    assert Analyzer.applies?(input())
    refute Analyzer.applies?(input(elements: Enum.take(input().elements, 2)))
  end

  test "reports a source it cannot open" do
    c = analyze(input(jar: "not a zip"))
    assert [%{code: :invalid_jar}] = c.diagnostics
    assert c.elements == []
  end

  test "reports a document its source does not have" do
    [artifact | _] = elements = input().elements

    missing =
      Element.new("resource_file", "app", "gone.html",
        parent: artifact.id,
        attributes: %{"path" => "BOOT-INF/classes/gone.html", "media_type" => "text/html"}
      )

    c = analyze(input(elements: [missing | elements]))
    assert [d] = for(d <- c.diagnostics, d.code == :skipped_entry, do: d)
    assert d.location == %{"source" => "app", "path" => "BOOT-INF/classes/gone.html"}
    refute by_key(c)["gone.html"]
  end

  test "reads the HTML files of any source; a screen is a child of what holds its file" do
    release = Element.new("artifact", "rel", "artifact", name: "rel")
    lib = Element.new("library", "rel", "path:lib/web-1.0", parent: release.id)

    template =
      Element.new("template", "rel", "web/priv/a.html",
        parent: lib.id,
        attributes: %{"path" => "lib/web-1.0/priv/a.html", "media_type" => "text/html"}
      )

    file =
      Element.new("resource_file", "rel", "web/priv/a.html",
        parent: lib.id,
        attributes: %{"path" => "lib/web-1.0/priv/a.html", "media_type" => "text/html"}
      )

    source = %SdmapSdk.Analyzer.SnapshotSource{
      id: "rel",
      type: "otp_release",
      mode: :pinned,
      items: []
    }

    input = %SdmapSdk.Analyzer.Input{
      sources: [source],
      read: fn "rel", "lib/web-1.0/priv/a.html" ->
        {:ok, "<title>A</title><a href=\"/x\">X</a>"}
      end,
      elements: [release, lib, file, template],
      links: [Link.new("represents", template.id, file.id)],
      options: %{}
    }

    c = analyze(input)
    assert [screen] = for(e <- c.elements, e.type == "screen", do: e)
    assert screen.key == "web/priv/a.html" and screen.parent == lib.id
    assert screen.attributes["ui"]["label"] == "A"
    assert for(l <- c.links, l.type == "represents", do: l.to) == [template.id]

    assert [interaction] = for(e <- c.elements, e.type == "interaction", do: e)
    assert interaction.parent == release.id
  end

  property "the result does not depend on the order of files, elements, links or dialects" do
    expected = canonical(analyze(input(dialects: dialects())))
    files = files()
    elements = elements(files)
    links = links(elements)

    check all(
            f <- StreamData.constant(files) |> StreamData.map(&Enum.shuffle/1),
            e <- StreamData.constant(elements) |> StreamData.map(&Enum.shuffle/1),
            l <- StreamData.constant(links) |> StreamData.map(&Enum.shuffle/1),
            d <- StreamData.constant(dialects()) |> StreamData.map(&Enum.shuffle/1),
            max_runs: 8
          ) do
      assert canonical(analyze(input(jar: jar(f), elements: e, links: l, dialects: d))) ==
               expected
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
    assert_received {:nested, _source, templates, templates, "templates"}
  end
end
