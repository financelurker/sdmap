# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapUi.AnalyzerTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  import SdmapUi.TestHelper

  alias SdmapSdk.{Element, Link, Ui}
  alias SdmapSpec.CanonicalJson
  alias SdmapUi.Analyzer

  doctest SdmapUi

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
    if System.get_env("SDMAP_UPDATE_GOLDEN") == "1" do
      File.mkdir_p!(Path.dirname(path))
      File.write!(path, actual)
    end

    assert actual == File.read!(path),
           "golden file differs; run with SDMAP_UPDATE_GOLDEN=1 to update it and review the diff"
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
      assert SdmapSpec.validate(:map, map_document(elements, links)) == :ok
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
      assert SdmapSpec.validate(:map, map_document(elements, links)) == :ok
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

    test "serves a request through an operation that it matches", ctx do
      pattern = operation("shop", "GET /{}")

      elements = ctx.elements ++ [pattern]

      links =
        ctx.links ++
          [Link.new("exposes", method("home()").id, pattern.id) | matches(elements)]

      c = analyze(elements, links)

      assert flow(elements, c) == [
               {"web shop GET /", "b.html", ["unspecified"]},
               {"web shop GET /gone", "b.html", ["unspecified"]}
             ]

      assert diagnostics(elements, c) == []
    end

    test "a pattern serves no constant segment that its typed variable does not take", ctx do
      pattern = %{
        operation("shop", "GET /{}")
        | attributes:
            Map.put(operation("shop", "GET /{}").attributes, "http", %{
              "variables" => [%{"name" => "id", "type" => "integer"}]
            })
      }

      elements = ctx.elements ++ [pattern]

      links =
        ctx.links ++ [Link.new("exposes", method("home()").id, pattern.id) | matches(elements)]

      c = analyze(elements, links)

      refute Enum.any?(flow(elements, c), &match?({"web shop GET /gone", _, _}, &1))
      assert Enum.any?(diagnostics(elements, c), &(inspect(&1) =~ "GET /gone"))
    end

    test "does not apply without interactions", ctx do
      refute Analyzer.applies?(input(Enum.reject(ctx.elements, &(&1.type == "interaction")), []))
      assert Analyzer.applies?(input(ctx.elements, []))
    end
  end

  describe "views of the serving code" do
    # A form posts to POST /save. Its code shows the form again on errors
    # of the binding and else redirects to GET /done/{id}, whose code
    # shows the view "b". GET /loop redirects to itself.
    setup do
      artifact = artifact()

      template = fn name ->
        Element.new("template", "app", "templates/#{name}.html",
          parent: artifact.id,
          attributes: %{"view_name" => name}
        )
      end

      a = Ui.screen(artifact, "templates/a.html", %{kind: "page"})
      b = Ui.screen(artifact, "templates/b.html", %{kind: "page"})
      ta = template.("a")
      tb = template.("b")
      button = Ui.ui_element(a, "button save", %{kind: "button"})
      link = Ui.ui_element(b, "link loop", %{kind: "link"})
      save = Ui.interaction(artifact, "web", "shop", "POST /save")
      loop = Ui.interaction(artifact, "web", "shop", "GET /loop")
      post = operation("shop", "POST /save")
      done = operation("shop", "GET /done/{}")
      looping = operation("shop", "GET /loop")

      views = fn m, list ->
        put_in(m.attributes, %{"spring" => %{"views" => list}})
      end

      on_save =
        views.(method("save()"), [
          %{
            "kind" => "view",
            "target" => "a",
            "outcome" => "error",
            "condition" => "hasErrors()"
          },
          %{"kind" => "redirect", "target" => "/done/{id}", "outcome" => "ok"}
        ])

      on_done = views.(method("done()"), [%{"kind" => "view", "target" => "b"}])
      on_loop = views.(method("loop()"), [%{"kind" => "redirect", "target" => "/loop"}])

      elements =
        [artifact, a, b, ta, tb, button, link, save, loop, post, done, looping] ++
          [on_save, on_done, on_loop]

      links = [
        Link.new("represents", a.id, ta.id),
        Link.new("represents", b.id, tb.id),
        Ui.offers(button, save),
        Ui.offers(link, loop),
        Link.new("requests", button.id, post.id),
        Link.new("requests", link.id, looping.id),
        Link.new("exposes", on_save.id, post.id),
        Link.new("exposes", on_done.id, done.id),
        Link.new("exposes", on_loop.id, looping.id)
      ]

      %{elements: elements, links: links, save: save, loop: loop}
    end

    test "an error shows the form again, a redirect the page its target shows", ctx do
      c = analyze(ctx.elements, ctx.links)

      assert flow(ctx.elements, c) == [
               {"web shop POST /save", "templates/a.html", ["error"]},
               {"web shop POST /save", "templates/b.html", ["ok"]}
             ]

      [enrichment] = Enum.filter(c.enrichments, &(&1.element == ctx.save.id))

      assert enrichment.attributes["outcomes"] == [
               %{
                 "name" => "error",
                 "feedback" => [
                   %{"kind" => "validation", "side" => "backend", "heuristic" => true}
                 ],
                 "heuristic" => true
               },
               %{"name" => "ok", "heuristic" => true}
             ]
    end

    test "a redirect that leads back to itself ends without a state", ctx do
      c = analyze(ctx.elements, ctx.links)
      refute Enum.any?(c.links, &(&1.type == "leads_to" and &1.from == ctx.loop.id))
      [enrichment] = Enum.filter(c.enrichments, &(&1.element == ctx.loop.id))
      assert [%{"name" => "unspecified"}] = enrichment.attributes["outcomes"]
    end

    test "the map is valid and the same in any order", ctx do
      c = analyze(ctx.elements, ctx.links)
      {elements, links} = merge(ctx.elements, ctx.links, c)
      assert SdmapSpec.validate(:map, map_document(elements, links)) == :ok

      assert canonical(analyze(Enum.reverse(ctx.elements), Enum.reverse(ctx.links))) ==
               canonical(c)
    end
  end

  # Many copies of an application serve the same paths, each redirecting
  # to the next: GET /a to /b/7, GET /b/{} to /c/7, and GET /c/{} shows
  # the view "c". The states of a redirect are found once per path, not
  # again for each method that serves it, or this would follow 120 * 120 * 120
  # chains and match each redirect against all 360 operations.
  @tag timeout: 5_000
  test "a chain of redirects that many methods serve is followed once" do
    artifact = artifact()
    screen = Ui.screen(artifact, "templates/c.html", %{kind: "page"})

    template =
      Element.new("template", "app", "templates/c.html",
        parent: artifact.id,
        attributes: %{"view_name" => "c"}
      )

    link = Ui.ui_element(screen, "link a", %{kind: "link"})
    go = Ui.interaction(artifact, "web", "shop", "GET /a")
    request = operation("shop", "GET /a")

    steps = [
      {"GET /a", "redirect", "/b/7"},
      {"GET /b/{}", "redirect", "/c/7"},
      {"GET /c/{}", "view", "c"}
    ]

    copies =
      for i <- 1..120, {address, kind, target} <- steps do
        op = %{operation("shop", address) | source: "app#{i}"}
        op = %{op | id: Element.new("operation", "app#{i}", op.key).id}
        m = method("#{address} #{i}")

        m = %{
          m
          | attributes: %{"spring" => %{"views" => [%{"kind" => kind, "target" => target}]}}
        }

        {[op, m], Link.new("exposes", m.id, op.id)}
      end

    elements =
      [artifact, screen, template, link, go, request] ++
        Enum.flat_map(copies, &elem(&1, 0))

    links =
      [
        Link.new("represents", screen.id, template.id),
        Ui.offers(link, go),
        Link.new("requests", link.id, request.id)
      ] ++ Enum.map(copies, &elem(&1, 1))

    c = analyze(elements, links)

    assert flow(elements, c) == [{"web shop GET /a", "templates/c.html", ["unspecified"]}]
  end

  test "has no options" do
    assert Analyzer.validate_options(%{}) == :ok

    assert Analyzer.validate_options(%{"x" => 1}) ==
             {:error, [{"/x", "is not an option of the ui analyzer"}]}
  end

  test "reports its progress; the result does not depend on it" do
    test = self()

    in1 =
      (fn ->
         {elements, links} = after_html()
         input(elements, links)
       end).()

    report = fn done, total, unit -> send(test, {:progress, done, total, unit}) end
    assert canonical(analyze_input(%{in1 | progress: report})) == canonical(analyze_input(in1))
    assert_received {:progress, total, total, "interactions"}
    assert total == Enum.count(in1.elements, &(&1.type == "interaction"))
  end

  defp analyze_input(input) do
    {:ok, c} = Analyzer.analyze(input)
    c
  end
end
