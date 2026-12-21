# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

ExUnit.start()

defmodule SdmapUi.TestHelper do
  @moduledoc false

  alias SdmapSdk.{Element, Link, Ui}
  alias SdmapSpec.Contract

  # What the html analyzer finds in its pet clinic fixture (plan 0052,
  # step 4), from its golden file: the user interfaces this analyzer reads.
  # Plugins do not depend on each other, so the tests read the file.
  @html Path.expand("../../html/test/golden/petclinic.jsonl", __DIR__)
  @fixtures Path.expand("../../html/test/fixtures/petclinic", __DIR__)
  @external_resource @html

  @doc "The paths of the documents of the html analyzer's fixture, below the classpath root, sorted."
  def documents do
    for path <- Path.wildcard(Path.join(@fixtures, "**/*.html")),
        do: Path.relative_to(path, @fixtures)
  end

  @doc "The artifact of the pet clinic."
  def artifact do
    Element.new("artifact", "app", "artifact",
      name: "petclinic.jar",
      attributes: %{"layout" => "spring-boot"}
    )
  end

  # The controller methods as `spring` would find them: the operation each
  # exposes, and the templates it renders.
  @controller [
    {"initFind()", "GET /owners/find", ["templates/owners/findOwners.html"]},
    {"processFind()", "GET /owners",
     ["templates/owners/findOwners.html", "templates/owners/ownersList.html"]},
    {"initCreationForm()", "GET /owners/new", ["templates/owners/createOrUpdateOwnerForm.html"]},
    {"initUpdate()", "GET /owners/{}/edit", ["templates/owners/createOrUpdateOwnerForm.html"]},
    {"processUpdate()", "POST /owners/{}/edit",
     ["templates/owners/createOrUpdateOwnerForm.html"]},
    {"showOwner()", "GET /owners/{}", ["templates/owners/ownerDetails.html"]},
    {"deleteOwner()", "DELETE /owners/{}", []}
  ]

  @doc "What `jar` and `spring` would find: the artifact, templates, resource files, controller methods and their operations."
  def elements do
    artifact = artifact()

    documents =
      for path <- documents() do
        type = if String.starts_with?(path, "templates/"), do: "template", else: "resource_file"

        Element.new(type, "app", path,
          parent: artifact.id,
          attributes: %{"path" => "BOOT-INF/classes/" <> path, "media_type" => "text/html"}
        )
      end

    list =
      Element.new("template", "app", "templates/owners/ownersList.html",
        parent: artifact.id,
        attributes: %{"path" => "BOOT-INF/classes/templates/owners/ownersList.html"}
      )

    backend =
      Enum.flat_map(@controller, fn {method, address, _} ->
        [method(method), operation("petclinic", address)]
      end)

    [artifact, list] ++ documents ++ backend
  end

  @doc "The `exposes` and `renders` links of the controller methods."
  def links do
    Enum.flat_map(@controller, fn {method, address, templates} ->
      m = method(method)

      [Link.new("exposes", m.id, operation("petclinic", address).id)] ++
        Enum.map(
          templates,
          &Link.new("renders", m.id, Element.new("template", "app", &1).id, %{"heuristic" => true})
        )
    end)
  end

  @doc "A controller method of the pet clinic."
  def method(name) do
    Element.new("function", "app", "org.example.OwnerController#" <> name <> "V",
      parent: artifact().id
    )
  end

  @doc "An `http` operation of the artifact."
  def operation(namespace, address) do
    Element.new("operation", "app", Contract.key("http", namespace, address),
      name: address,
      parent: artifact().id,
      attributes: %{"contract" => Contract.attribute("call", "http", namespace, address)}
    )
  end

  @doc "The input of an analyzer: the jar source `app` with `elements` and `links`."
  def input(elements, links) do
    sha = String.duplicate("0", 64)

    %SdmapSdk.Analyzer.Input{
      sources: [
        %SdmapSdk.Analyzer.SnapshotSource{
          id: "app",
          type: "jar",
          mode: :pinned,
          items: [
            %{
              key: "artifact",
              sha256: sha,
              size: 0,
              origin: "build/petclinic.jar",
              revision: "sha256:" <> sha
            }
          ]
        }
      ],
      read: fn _, _ -> {:error, :not_read} end,
      elements: elements,
      links: links,
      options: %{},
      dialects: []
    }
  end

  @doc """
  The map after `contribution`: its elements with enrichments applied
  (as the core applies them: `diagnostics` are joined) and its links.
  """
  def merge(elements, links, contribution) do
    by_id =
      Enum.reduce(contribution.enrichments, Map.new(elements, &{&1.id, &1}), fn en, acc ->
        Map.update!(acc, en.element, &enrich(&1, en))
      end)

    {Enum.sort_by(Map.values(by_id) ++ contribution.elements, & &1.id),
     Enum.sort_by(links ++ contribution.links, &Link.sort_key/1)}
  end

  defp enrich(element, enrichment) do
    attributes =
      Map.merge(element.attributes, enrichment.attributes, fn
        "diagnostics", old, new -> Ui.diagnostics(old ++ new)
        _key, _old, new -> new
      end)

    %{
      element
      | layers: Enum.sort(Enum.uniq(element.layers ++ enrichment.layers)),
        attributes: attributes
    }
  end

  @doc "The pet clinic after `jar`, `spring` and `html`: `{elements, links}`."
  def after_html do
    lines = @html |> File.read!() |> String.split("\n", trim: true) |> Enum.map(&JSON.decode!/1)

    found = for %{"type" => _, "key" => _} = e <- lines, do: element(e)

    links =
      for %{"from" => from, "to" => to, "type" => type} = l <- lines,
          do: Link.new(type, from, to, l["attributes"])

    enrichments =
      for %{"enrich" => id} = e <- lines,
          do: SdmapSdk.Enrichment.new(id, layers: e["layers"], attributes: e["attributes"])

    # An operation that html created is the one that spring found, too.
    ids = MapSet.new(found, & &1.id)
    before = Enum.reject(elements(), &MapSet.member?(ids, &1.id))

    {elements, links} =
      merge(before, links(), %SdmapSdk.Analyzer.Contribution{
        elements: found,
        links: links,
        enrichments: enrichments
      })

    {elements, links ++ matches(elements)}
  end

  @doc """
  The `matches` links between operations that SDMap adds before `ui`
  runs (`SdmapCore.Matches`, which plugins cannot call): the same
  technology and namespace, overlapping address patterns whose path
  variables fit.
  """
  def matches(elements) do
    ops =
      for %Element{type: "operation", attributes: %{"contract" => c} = a} = e <- elements,
          paths = SdmapSpec.Pattern.contract_paths(a),
          paths != [],
          do: {e, c, paths}

    for {a, ca, pa} <- ops,
        {b, cb, pb} <- ops,
        a.id < b.id,
        ca["id"] != cb["id"],
        {ca["technology"], ca["namespace"]} == {cb["technology"], cb["namespace"]},
        basis = SdmapSpec.Pattern.best_overlap(ca["technology"], pa, pb),
        basis != nil,
        SdmapSpec.Pattern.variables_fit?(a.attributes, b.attributes),
        do:
          Link.new("matches", a.id, b.id, %{
            "heuristic" => true,
            "basis" => Atom.to_string(basis)
          })
  end

  defp element(json) do
    %Element{
      id: json["id"],
      type: json["type"],
      key: json["key"],
      name: json["name"],
      source: json["source"],
      parent: json["parent"],
      layers: json["layers"],
      attributes: json["attributes"]
    }
  end

  @doc "A map document of `elements` and `links`, as SDMap writes it."
  def map_document(elements, links) do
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
      "links" => links |> Enum.sort_by(&Link.sort_key/1) |> Enum.map(&Link.to_json/1)
    }
  end
end
