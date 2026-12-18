# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmUi.AnalyzerTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  import SdmUi.TestHelper

  alias SdmSdk.{Element, Link, Ui}
  alias SdmSpec.CanonicalJson
  alias SdmUi.Analyzer

  doctest SdmUi

  @golden Path.expand("golden/petclinic.jsonl", __DIR__)
  @find "templates/owners/findOwners.html"
  @edit "templates/owners/createOrUpdateOwnerForm.html"
  @details "templates/owners/ownerDetails.html"
  @layout "templates/fragments/layout.html"

  # The contribution in a canonical, diff-friendly form: one JSON value per
  # line, links by from, type and to, enrichments, then diagnostics.
  defp canonical(c) do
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
      Enum.map(c.elements, &Element.to_json/1) ++ links ++ enrichments ++ diagnostics,
      &(CanonicalJson.encode!(&1) <> "\n")
    )
  end

  defp golden(path, actual) do
    if System.get_env("SDM_UPDATE_GOLDEN") == "1" do
      File.mkdir_p!(Path.dirname(path))
      File.write!(path, actual)
    end

    assert actual == File.read!(path),
           "golden file differs; run with SDM_UPDATE_GOLDEN=1 to update it and review the diff"
  end

  defp analyze(elements, links) do
    {:ok, c} = Analyzer.analyze(input(elements, links))
    c
  end

  defp key(elements, id), do: Enum.find(elements, &(&1.id == id)).key

  # The flow as `{interaction key, state key, outcomes}`, sorted.
  defp flow(elements, c) do
    c.links
    |> Enum.filter(&(&1.type == "leads_to"))
    |> Enum.map(&{key(elements, &1.from), key(elements, &1.to), &1.attributes["outcomes"]})
    |> Enum.sort()
  end

  defp diagnostics(elements, c) do
    for e <- c.enrichments,
        d <- Map.get(e.attributes, "diagnostics", []),
        do: {key(elements, e.element), d["detail"], d["line"]}
  end

  describe "the pet clinic" do
    setup do
      {elements, links} = after_html()
      %{elements: elements, links: links, c: analyze(elements, links)}
    end

    test "matches the golden file", %{c: c} do
      golden(@golden, canonical(c))
    end

    test "makes a map that the specification accepts", %{elements: elements, links: links, c: c} do
      {elements, links} = merge(elements, links, c)
      assert SdmSpec.validate(:map, map_document(elements, links)) == :ok
    end

    test "leads from interactions to the screens that the serving code renders", ctx do
      assert flow(ctx.elements, ctx.c) == [
               {"web petclinic GET /owners", @find, ["unspecified"]},
               {"web petclinic GET /owners/1/edit", @edit, ["unspecified"]},
               {"web petclinic GET /owners/find", @find, ["unspecified"]},
               {"web petclinic GET /owners/new", @edit, ["unspecified"]}
             ]

      assert Enum.all?(ctx.c.links, &(&1.attributes["heuristic"] == true))
    end

    test "gives the interactions with a next state the unspecified outcome", ctx do
      outcomes =
        for e <- ctx.c.enrichments,
            o = e.attributes["outcomes"],
            o != nil,
            do: {key(ctx.elements, e.element), o}

      assert Enum.sort(outcomes) ==
               for(
                 address <- [
                   "GET /owners",
                   "GET /owners/1/edit",
                   "GET /owners/find",
                   "GET /owners/new"
                 ],
                 do:
                   {"web petclinic " <> address,
                    [%{"name" => "unspecified", "heuristic" => true}]}
               )
    end

    test "reports requests that no code serves at the nearest screen or area", ctx do
      nav = @layout <> " > navigation 1"

      assert Enum.sort(diagnostics(ctx.elements, ctx.c)) == [
               {"static/index.html > dialog about > form 1", "POST /feedback", 10},
               {nav, "GET /", 16},
               {nav, "GET /oups", 20},
               {nav, "GET /vets.html", 19},
               {@details <> " > form delete", "DELETE /owners/1/archive", 17},
               {@details <> " > form delete", "DELETE /owners/1/archive", 18}
             ]
    end

    test "keeps unresolved addresses open", ctx do
      form = Enum.find(ctx.elements, &(&1.key == @edit <> " > form add-owner-form"))
      assert Enum.any?(form.attributes["diagnostics"], &(&1["code"] == "unresolved_address"))
      refute Enum.any?(ctx.c.links, &(&1.from == form.id or &1.to == form.id))
      refute Enum.any?(ctx.c.enrichments, &(&1.element == form.id))
    end

    test "appends to diagnostics that an area has already", ctx do
      nav = Enum.find(ctx.elements, &(&1.key == @layout <> " > navigation 1"))
      assert [%{"code" => "script_not_analyzed"}] = nav.attributes["diagnostics"]

      {elements, _} = merge(ctx.elements, ctx.links, ctx.c)
      merged = Enum.find(elements, &(&1.id == nav.id)).attributes["diagnostics"]

      assert Enum.map(merged, & &1["code"]) |> Enum.frequencies() == %{
               "script_not_analyzed" => 1,
               "unserved_request" => 3
             }

      assert merged == Ui.diagnostics(merged)
    end

    test "is the same when built twice", %{elements: elements, links: links} do
      assert canonical(analyze(elements, links)) == canonical(analyze(elements, links))
    end

    property "does not depend on the order of elements and links", ctx do
      expected = canonical(ctx.c)

      check all(
              seed <- StreamData.integer(),
              max_runs: 15
            ) do
        :rand.seed(:exsss, {seed, seed, seed})

        assert canonical(analyze(Enum.shuffle(ctx.elements), Enum.shuffle(ctx.links))) ==
                 expected
      end
    end
  end

  describe "a map built by hand" do
    setup do
      artifact = artifact()
      screen = Ui.screen(artifact, "a.html", %{kind: "page"})
      other = Ui.screen(artifact, "b.html", %{kind: "page"})
      nav = Ui.shared_area(artifact, "layout.html", "nav", %{kind: "navigation"})

      link =
        Ui.ui_element(nav, "link home", %{
          kind: "link",
          location: Ui.location("layout.html", 3, 5)
        })

      dead =
        Ui.ui_element(nav, "link dead", %{
          kind: "link",
          location: Ui.location("layout.html", 4, 5)
        })

      home = Ui.interaction(artifact, "web", "shop", "GET /")
      gone = Ui.interaction(artifact, "web", "shop", "GET /gone")
      served = operation("shop", "GET /")
      unserved = operation("shop", "GET /gone")
      method = method("home()")
      template = Element.new("template", "app", "b.html", parent: artifact.id)

      elements = [
        artifact,
        screen,
        other,
        nav,
        link,
        dead,
        home,
        gone,
        served,
        unserved,
        method,
        template
      ]

      links = [
        Ui.includes(screen, nav),
        Ui.includes(other, nav),
        Ui.offers(link, home),
        Ui.offers(dead, gone),
        Link.new("requests", link.id, served.id),
        Link.new("requests", dead.id, unserved.id),
        Link.new("exposes", method.id, served.id),
        Link.new("renders", method.id, template.id, %{"heuristic" => true}),
        Link.new("represents", other.id, template.id)
      ]

      %{elements: elements, links: links, nav: nav, home: home, other: other}
    end

    test "records the flow and diagnostics of a shared area once", ctx do
      c = analyze(ctx.elements, ctx.links)
      assert flow(ctx.elements, c) == [{"web shop GET /", "b.html", ["unspecified"]}]
      assert diagnostics(ctx.elements, c) == [{"layout.html > nav", "GET /gone", 4}]

      {elements, links} = merge(ctx.elements, ctx.links, c)
      assert SdmSpec.validate(:map, map_document(elements, links)) == :ok
    end

    test "keeps outcomes that an interaction has", ctx do
      with_ok = fn outcomes ->
        Enum.map(ctx.elements, fn
          %{id: id} = e when id == ctx.home.id ->
            put_in(e.attributes["outcomes"], outcomes)

          e ->
            e
        end)
      end

      c = analyze(with_ok.([Ui.outcome("ok")]), ctx.links)
      assert flow(ctx.elements, c) == []
      refute Enum.any?(c.enrichments, &(&1.element == ctx.home.id))

      both = Ui.outcomes([Ui.outcome("ok"), Ui.outcome("unspecified", heuristic: true)])
      c = analyze(with_ok.(both), ctx.links)
      assert flow(ctx.elements, c) == [{"web shop GET /", "b.html", ["unspecified"]}]
      refute Enum.any?(c.enrichments, &(&1.element == ctx.home.id))
    end

    test "reports nothing without code that serves the namespace", ctx do
      links = Enum.reject(ctx.links, &(&1.type == "exposes"))
      c = analyze(ctx.elements, links)
      assert c.links == [] and c.enrichments == []
    end

    test "serves a request through an operation whose pattern overlaps", ctx do
      pattern = operation("shop", "GET /{}")

      elements = ctx.elements ++ [pattern]

      links =
        ctx.links ++
          [Link.new("exposes", method("home()").id, pattern.id)]

      c = analyze(elements, links)

      assert flow(elements, c) == [
               {"web shop GET /", "b.html", ["unspecified"]},
               {"web shop GET /gone", "b.html", ["unspecified"]}
             ]

      assert diagnostics(elements, c) == []
    end

    test "does not apply without interactions", ctx do
      refute Analyzer.applies?(input(Enum.reject(ctx.elements, &(&1.type == "interaction")), []))
      assert Analyzer.applies?(input(ctx.elements, []))
    end
  end

  test "has no options" do
    assert Analyzer.validate_options(%{}) == :ok

    assert Analyzer.validate_options(%{"x" => 1}) ==
             {:error, [{"/x", "is not an option of the ui analyzer"}]}
  end
end
