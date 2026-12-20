# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmapSdk.UiTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmapSdk.{Element, Enrichment, Link, Ui}
  alias SdmapSpec.{Contract, Id}

  doctest SdmapSdk.Ui

  @source "app"
  @classes "BOOT-INF/classes/"
  @edit "templates/owners/createOrUpdateOwnerForm.html"
  @details "templates/owners/ownerDetails.html"

  defp artifact, do: Element.new("artifact", @source, "petclinic.jar")

  # A small pet clinic, as an html analyzer with the helpers would build
  # it: two screens that include one navigation bar, an edit form with a
  # field and a button, and the interactions they offer.
  defp pet_clinic do
    artifact = artifact()

    edit =
      Ui.screen(artifact, @edit, %{kind: "page", location: Ui.location(@classes <> @edit, 1, 1)},
        attributes: %{
          "diagnostics" => [
            Ui.diagnostic("script_not_analyzed", "html",
              path: @classes <> @edit,
              line: 40,
              column: 3
            ),
            Ui.diagnostic("external_resource", "html",
              path: @classes <> @edit,
              line: 5,
              column: 5
            )
          ]
        }
      )

    details = Ui.screen(artifact, @details, %{kind: "page", label: "Owner Information"})

    nav =
      Ui.shared_area(artifact, "templates/fragments/layout.html", "nav", %{kind: "navigation"})

    [{find_name, find_order}] = Ui.siblings([{"link", "Find owners"}])

    find_link =
      Ui.ui_element(nav, find_name, %{
        kind: "link",
        label_key: "findOwners",
        source_order: find_order
      })

    [{form_name, form_order}] = Ui.siblings([{"form", "owner"}])
    form = Ui.area(edit, form_name, %{kind: "form", source_order: form_order})
    [{field_name, 0}, {button_name, 1}] = Ui.siblings([{"field", "lastName"}, {"button", nil}])

    last_name =
      Ui.ui_element(form, field_name, %{kind: "field", label: "Last Name", source_order: 0})

    save =
      Ui.ui_element(form, button_name, %{
        kind: "button",
        label: "Update Owner",
        source_order: 1,
        conditional: true
      })

    save_owner =
      Ui.interaction(artifact, "web", "petclinic", "POST /owners/{}/edit",
        outcomes: [
          Ui.outcome("ok"),
          Ui.outcome("error",
            heuristic: true,
            feedback: [Ui.feedback("validation", side: "backend", heuristic: true)]
          )
        ]
      )

    find_owners =
      Ui.interaction(artifact, "web", "petclinic", "GET /owners/find",
        outcomes: [Ui.outcome("ok")]
      )

    elements = [
      artifact,
      edit,
      details,
      nav,
      find_link,
      form,
      last_name,
      save,
      save_owner,
      find_owners
    ]

    links = [
      Ui.offers(save, save_owner),
      Ui.offers(find_link, find_owners),
      Ui.leads_to(save_owner, details, ["ok"]),
      Ui.leads_to(save_owner, edit, ["error"], heuristic: true),
      Ui.leads_to(find_owners, details, ["ok"]),
      Ui.includes(edit, nav),
      Ui.includes(details, nav, conditional: true)
    ]

    {elements, links}
  end

  defp map({elements, links}) do
    %{
      "spec_version" => "0.1.0",
      "name" => "Pet clinic",
      "sources" => [
        %{
          "id" => @source,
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

  describe "elements and links" do
    test "make a map that the specification accepts" do
      assert SdmapSpec.validate(:map, map(pet_clinic())) == :ok
    end

    test "have the keys and ids that the specification defines" do
      {elements, _} = pet_clinic()
      keys = Map.new(elements, &{&1.key, &1})

      form = keys[@edit <> " > form owner"]
      assert form.type == "area"
      assert form.id == Id.element_id("area", @source, @edit <> " > form owner")
      assert form.parent == Id.element_id("screen", @source, @edit)
      assert keys[@edit <> " > form owner > field lastName"].type == "ui_element"
      assert keys[@edit <> " > form owner > button 1"].attributes["ui"]["conditional"] == true

      nav = keys["templates/fragments/layout.html > nav"]
      assert nav.parent == artifact().id
      assert Enum.all?(elements -- [artifact()], &(&1.layers == ["ui"]))

      interaction = keys["web petclinic POST /owners/{}/edit"]
      assert interaction.type == "interaction"

      assert interaction.attributes["contract"]["id"] ==
               Contract.id("interaction", "web", "petclinic", "POST /owners/{}/edit")

      assert Enum.map(interaction.attributes["outcomes"], & &1["name"]) == ["error", "ok"]
    end

    test "name a screen by its label, else by its key" do
      assert Ui.screen(artifact(), "a.html", %{kind: "page"}).name == "a.html"
      assert Ui.screen(artifact(), "a.html", %{kind: "page", label: "A"}).name == "A"
      assert Ui.screen(artifact(), "a.html", %{kind: "page"}, name: "B").name == "B"
    end

    test "an unknown namespace is nil" do
      i = Ui.interaction(artifact(), "web", "", "GET /")
      assert i.key == "web - GET /"
      assert i.attributes["contract"]["namespace"] == nil
    end

    test "sort embedded code and diagnostics, and leave out empty lists" do
      code = fn offset ->
        %{
          "language" => "js",
          "kind" => "script",
          "path" => "a",
          "offset" => offset,
          "length" => 1,
          "line" => 1,
          "column" => 1
        }
      end

      screen =
        Ui.screen(artifact(), "a", %{kind: "page"},
          attributes: %{"embedded_code" => [code.(9), code.(2), code.(9)], "diagnostics" => []}
        )

      assert Enum.map(screen.attributes["embedded_code"], & &1["offset"]) == [2, 9]
      refute Map.has_key?(screen.attributes, "diagnostics")
    end

    test "leads_to sorts its outcomes, includes marks a condition" do
      assert Ui.leads_to("i", "s", ["ok", "error", "ok"]).attributes == %{
               "outcomes" => ["error", "ok"]
             }

      assert Ui.leads_to("i", "s", ["ok"], heuristic: true).attributes["heuristic"] == true
      assert Ui.includes("s", "a").attributes == %{}
      assert Ui.includes("s", "a", conditional: true).attributes == %{"conditional" => true}
      assert %Link{type: "offers", from: "e", to: "i"} = Ui.offers("e", "i")
    end

    test "offers keeps the hints it knows, trimmed and cut" do
      link =
        Ui.offers("e", "i",
          hints: %{
            "event" => " click ",
            "target" => "",
            "swap" => String.duplicate("x", 300),
            "code" => "x()"
          },
          heuristic: true
        )

      assert link.attributes == %{
               "event" => "click",
               "swap" => String.duplicate("x", 200),
               "heuristic" => true
             }
    end

    test "script addresses" do
      assert Ui.script_address("confirmDelete") == "script confirmDelete"
      assert Ui.script_address("$.app._save1") == "script $.app._save1"
      assert_raise ArgumentError, fn -> Ui.script_address("a b") end
      assert_raise ArgumentError, fn -> Ui.script_address("a.") end
      assert_raise ArgumentError, fn -> Ui.script_address("f()") end
      refute Ui.script_address?("script a()")
      refute Ui.script_address?("POST /a")
    end

    test "reject kinds, codes and outcome names that are not words" do
      assert_raise ArgumentError, fn -> Ui.ui(%{kind: "Button"}) end
      assert_raise ArgumentError, fn -> Ui.diagnostic("bad code", "html") end
      assert_raise ArgumentError, fn -> Ui.outcome("OK") end
      assert_raise ArgumentError, fn -> Ui.leads_to("i", "s", ["no way"]) end
    end
  end

  describe "outcomes/1" do
    test "merges outcomes of the same name and sorts their feedback" do
      a =
        Ui.outcome("error",
          heuristic: true,
          feedback: [Ui.feedback("validation", side: "frontend")]
        )

      b = Ui.outcome("error", feedback: [Ui.feedback("message", key: "x")])

      assert Ui.outcomes([b, Ui.outcome("ok"), a]) == [
               %{
                 "name" => "error",
                 "feedback" => [
                   %{"kind" => "message", "key" => "x"},
                   %{"kind" => "validation", "side" => "frontend"}
                 ]
               },
               %{"name" => "ok"}
             ]
    end

    test "keeps heuristic only if every outcome of the name is" do
      assert Ui.outcomes([Ui.outcome("ok", heuristic: true), Ui.outcome("ok", heuristic: true)]) ==
               [%{"name" => "ok", "heuristic" => true}]
    end
  end

  describe "siblings/1" do
    test "rank children without a name among all siblings of their kind" do
      assert Ui.siblings([{"button", nil}, {"link", nil}, {"button", "x"}, {"button", nil}]) ==
               [{"button 1", 0}, {"link 1", 1}, {"button x", 2}, {"button 3", 3}]
    end

    test "never give two siblings the same local name" do
      names =
        [{"button", nil}, {"button", "1"}, {"button", "1"}, {"button", "2"}, {"button", ""}]
        |> Ui.siblings()
        |> Enum.map(&elem(&1, 0))

      assert names == Enum.uniq(names)
      assert names == ["button 1", "button 1 (2)", "button 1 (3)", "button 2", "button 5"]

      assert Ui.siblings([{"button", "2"}, {"button", "2"}]) ==
               [{"button 2", 0}, {"button 2 (2)", 1}]
    end

    test "number repeated names among the siblings of that name, from 2" do
      assert Ui.siblings([{"button", "save"}, {"link", nil}, {"button", "save"}]) ==
               [{"button save", 0}, {"link 1", 1}, {"button save (2)", 2}]

      # A new sibling of another name changes no local name.
      assert Ui.siblings([{"button", "cancel"}, {"button", "save"}, {"button", "save"}])
             |> Enum.map(&elem(&1, 0)) == ["button cancel", "button save", "button save (2)"]

      assert Ui.siblings([{"button", "save (2)"}, {"button", "save"}, {"button", "save"}])
             |> Enum.map(&elem(&1, 0)) == ["button save (2)", "button save", "button save (3)"]
    end

    property "local names are unique and source orders are 0..n-1" do
      check all(
              children <-
                list_of(
                  tuple(
                    {member_of(~w(button link)), one_of([constant(nil), member_of(~w(a b 1 2))])}
                  )
                )
            ) do
        result = Ui.siblings(children)
        names = Enum.map(result, &elem(&1, 0))
        assert names == Enum.uniq(names)
        assert Enum.map(result, &elem(&1, 1)) == Enum.to_list(0..(length(children) - 1)//1)
      end
    end
  end

  describe "contribute/4" do
    test "leaves out what the map has, and sorts the rest" do
      {elements, links} = pet_clinic()
      by_id = Map.new(Enum.take(elements, 3), &{&1.id, &1})

      {new, new_links, enrichments, warnings} =
        Ui.contribute(Enum.reverse(elements), Enum.reverse(links), by_id, Enum.take(links, 2))

      assert new == elements |> Enum.drop(3) |> Enum.sort_by(& &1.id)
      assert new_links == links |> Enum.drop(2) |> Enum.sort_by(&Link.sort_key/1)
      assert enrichments == []
      assert warnings == []
    end

    test "merges an element that a contribution has twice" do
      a =
        Ui.screen(artifact(), "a", %{kind: "page"},
          attributes: %{"diagnostics" => [Ui.diagnostic("x", "html")]}
        )

      b =
        Ui.screen(artifact(), "a", %{kind: "page", label_key: "k"},
          attributes: %{"diagnostics" => [Ui.diagnostic("y", "thymeleaf")]}
        )

      {[merged], [], [], []} = Ui.contribute([a, b], [], %{}, [])
      assert merged.attributes["ui"] == %{"kind" => "page", "label_key" => "k"}
      assert Enum.map(merged.attributes["diagnostics"], & &1["code"]) == ["x", "y"]
      assert {[^merged], [], [], []} = Ui.contribute([b, a], [], %{}, [])
    end

    test "keeps the smallest of disagreeing values and warns" do
      a =
        Ui.ui_element(Ui.screen(artifact(), "s", %{kind: "page"}), "button x", %{
          kind: "button",
          label: "B"
        })

      b = %{a | attributes: put_in(a.attributes, ["ui", "label"], "A")}

      {[merged], _, _, [warning]} = Ui.contribute([a, b], [], %{}, [])
      assert merged.attributes["ui"]["label"] == "A"
      assert warning.code == :conflicting_ui_element
      assert {[^merged], _, _, [^warning]} = Ui.contribute([b, a], [], %{}, [])
    end

    test "turns what is new about an existing element into an enrichment" do
      screen = Ui.screen(artifact(), "a", %{kind: "page"})

      more = %{
        screen
        | attributes: Map.put(screen.attributes, "diagnostics", [Ui.diagnostic("x", "js")]),
          layers: ["js", "ui"]
      }

      {[], [], [enrichment], []} = Ui.contribute([more], [], %{screen.id => screen}, [])

      assert enrichment == %Enrichment{
               element: screen.id,
               layers: ["js"],
               attributes: %{"diagnostics" => [%{"code" => "x", "analyzer" => "js"}]}
             }

      changed = %{screen | attributes: %{"ui" => %{"kind" => "dialog"}}}
      {[], [], [], [warning]} = Ui.contribute([changed], [], %{screen.id => screen}, [])
      assert warning.location == %{"element" => screen.id}
    end

    test "adds the diagnostics that an existing element does not have yet" do
      old = Ui.diagnostic("script_not_analyzed", "html", line: 3)
      new = Ui.diagnostic("unserved_request", "ui", line: 2, detail: "GET /")
      screen = Ui.screen(artifact(), "a", %{kind: "page"}, attributes: %{"diagnostics" => [old]})
      more = put_in(screen.attributes["diagnostics"], [old, new])

      assert {[], [], [enrichment], []} = Ui.contribute([more], [], %{screen.id => screen}, [])
      assert enrichment.attributes == %{"diagnostics" => [new]}

      assert {[], [], [], []} = Ui.contribute([screen], [], %{screen.id => screen}, [])
    end

    test "keeps a link once and merges its attributes" do
      {[], [link], [], []} =
        Ui.contribute(
          [],
          [Ui.includes("s", "a"), Ui.includes("s", "a", conditional: true)],
          %{},
          []
        )

      assert link.attributes == %{"conditional" => true}
    end
  end

  describe "presents/3, carries/3 and join_information/1" do
    test "name fields sorted and leave out what is not given" do
      assert Ui.presents("s", "c", shows: ["b", "a", "a"], edits: [], heuristic: true).attributes ==
               %{"shows" => ["a", "b"], "heuristic" => true}

      assert Ui.carries("i", "c").attributes == %{"input" => []}
      assert Ui.carries("i", "c", output: ["x"]).attributes == %{"output" => ["x"]}
    end

    test "object errors are all or global, and all includes global when joined" do
      assert Ui.presents("s", "c", object_errors: "global").attributes ==
               %{"object_errors" => "global"}

      assert_raise ArgumentError, fn -> Ui.presents("s", "c", object_errors: "some") end

      joined =
        Ui.join_information([
          Ui.presents("s", "c", object_errors: "global"),
          Ui.presents("s", "c", object_errors: "all"),
          Ui.presents("s", "c", shows: ["a"])
        ])

      assert [%Link{attributes: %{"object_errors" => "all", "shows" => ["a"]}}] = joined
    end

    test "join links of the same ends, keep others, and sort" do
      calls = Link.new("calls", "a", "b")

      links = [
        Ui.presents("s", "c", shows: ["b"]),
        calls,
        Ui.presents("s", "c", errors: ["a"], heuristic: true),
        Ui.presents("s", "c", shows: ["a"]),
        Ui.carries("i", "c", input: ["x"], name: "owner"),
        Ui.carries("i", "c", input: [], name: "form"),
        Ui.carries("i", "d", output: ["y"])
      ]

      joined = Ui.join_information(links)
      assert joined == Ui.join_information(Enum.reverse(links))
      assert calls in joined

      by = Map.new(joined, &{{&1.type, &1.from, &1.to}, &1.attributes})

      assert by[{"presents", "s", "c"}] ==
               %{"shows" => ["a", "b"], "errors" => ["a"], "heuristic" => true}

      assert by[{"carries", "i", "c"}] == %{"input" => [], "name" => "form"}
      assert by[{"carries", "i", "d"}] == %{"output" => ["y"]}
      assert length(joined) == 4
    end
  end

  describe "determinism" do
    property "permuted input gives the same ids and the same contribution" do
      {elements, links} = pet_clinic()
      expected = Ui.contribute(elements, links, %{}, [])

      check all(
              e <- shuffled(elements),
              l <- shuffled(links)
            ) do
        assert Ui.contribute(e, l, %{}, []) == expected
      end
    end

    property "the same thing gets the same id whichever analyzer comes first" do
      {elements, links} = pet_clinic()

      check all(
              split <- integer(0..length(elements)),
              order <- shuffled(elements)
            ) do
        {first, second} = Enum.split(order, split)

        # One analyzer contributes `first`, a later one `second` and then
        # everything again; the other order gives the same map.
        map_ab = two_analyzers(first, second ++ elements, links)
        map_ba = two_analyzers(second, first ++ elements, links)
        assert map_ab == map_ba
        assert Enum.map(map_ab, & &1.id) == elements |> Enum.map(& &1.id) |> Enum.sort()
      end
    end
  end

  defp two_analyzers(first, second, links) do
    {a, _, _, _} = Ui.contribute(first, links, %{}, [])
    by_id = Map.new(a, &{&1.id, &1})
    {b, _, _, _} = Ui.contribute(second, links, by_id, [])
    Enum.sort_by(a ++ b, & &1.id)
  end

  defp shuffled(list) do
    list
    |> Enum.map(fn x -> tuple({integer(), constant(x)}) end)
    |> fixed_list()
    |> map(fn pairs -> pairs |> Enum.sort_by(&elem(&1, 0)) |> Enum.map(&elem(&1, 1)) end)
  end
end
