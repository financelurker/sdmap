# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapUml.UiTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmapSdk.{Element, Link}

  defp ui(kind, order, extra \\ %{}),
    do: %{"ui" => Map.merge(%{"kind" => kind, "source_order" => order}, extra)}

  defp interaction(address, outcomes) do
    Element.new("interaction", "app", "web app " <> address,
      name: address,
      attributes: %{
        "contract" => %{
          "concept" => "interaction",
          "technology" => "web",
          "namespace" => "app",
          "address" => address
        },
        "outcomes" => outcomes
      }
    )
  end

  defp operation(address) do
    Element.new("operation", "app", "http app " <> address,
      name: address,
      attributes: %{
        "contract" => %{
          "concept" => "call",
          "technology" => "http",
          "namespace" => "app",
          "address" => address
        }
      }
    )
  end

  defp diagnostic(code, line),
    do: %{"code" => code, "analyzer" => "html", "path" => "x.html", "line" => line, "column" => 1}

  # A small pet clinic: two owner screens that include a shared navigation,
  # a vets screen, and interactions with and without a next state.
  def map do
    app = Element.new("artifact", "app", "app", name: "app 1.0")

    owners =
      Element.new("screen", "app", "templates/owners/list.html",
        name: "Owners",
        parent: app.id,
        attributes: ui("page", 0)
      )

    edit =
      Element.new("screen", "app", "templates/owners/edit.html",
        name: "Edit owner",
        parent: app.id,
        attributes: Map.put(ui("page", 0), "diagnostics", [diagnostic("script_not_analyzed", 9)])
      )

    vets =
      Element.new("screen", "app", "templates/vets/list.html",
        name: "Vets",
        parent: app.id,
        attributes: ui("page", 0)
      )

    nav =
      Element.new("area", "app", "templates/fragments/layout.html > nav",
        name: "nav",
        parent: app.id,
        attributes: ui("fragment", 0)
      )

    form =
      Element.new("area", "app", "templates/owners/edit.html > form owner",
        name: "form owner",
        parent: edit.id,
        attributes: Map.put(ui("form", 0), "diagnostics", [diagnostic("unresolved_address", 3)])
      )

    field =
      Element.new("ui_element", "app", form.key <> " > field lastName",
        name: "Last name",
        parent: form.id,
        attributes: ui("field", 0, %{"label" => "Last name"})
      )

    save =
      Element.new("ui_element", "app", form.key <> " > button save",
        name: "Save",
        parent: form.id,
        attributes: ui("button", 1, %{"label" => "Save"})
      )

    edit_link =
      Element.new("ui_element", "app", owners.key <> " > link Edit",
        name: "Edit",
        parent: owners.id,
        attributes: ui("link", 1, %{"label" => "Edit", "conditional" => true})
      )

    help =
      Element.new("ui_element", "app", owners.key <> " > link Help",
        name: "Help",
        parent: owners.id,
        attributes: ui("link", 0, %{"label" => "Help", "repeated" => true})
      )

    vets_link =
      Element.new("ui_element", "app", nav.key <> " > link Vets",
        name: "Vets",
        parent: nav.id,
        attributes: ui("link", 0, %{"label" => "Vets"})
      )

    i_edit = interaction("GET /owners/1/edit", [%{"name" => "unspecified", "heuristic" => true}])
    i_save = interaction("POST /owners/1/edit", [%{"name" => "error"}, %{"name" => "ok"}])
    i_vets = interaction("GET /vets", [%{"name" => "unspecified", "heuristic" => true}])
    i_help = interaction("GET /help", [])

    op_edit = operation("GET /owners/1/edit")
    op_pattern = operation("GET /owners/{}/edit")
    op_save = operation("POST /owners/1/edit")

    controller =
      Element.new("unit", "app", "org.app.OwnerController",
        name: "org.app.OwnerController",
        parent: app.id
      )

    init =
      Element.new("function", "app", "org.app.OwnerController#initEdit()",
        name: "initEdit()",
        parent: controller.id
      )

    process =
      Element.new("function", "app", "org.app.OwnerController#processEdit()",
        name: "processEdit()",
        parent: controller.id
      )

    elements = [
      app,
      owners,
      edit,
      vets,
      nav,
      form,
      field,
      save,
      edit_link,
      help,
      vets_link,
      i_edit,
      i_save,
      i_vets,
      i_help,
      op_edit,
      op_pattern,
      op_save,
      controller,
      init,
      process
    ]

    unspecified = %{"outcomes" => ["unspecified"], "heuristic" => true}

    links = [
      Link.new("includes", owners.id, nav.id),
      Link.new("includes", edit.id, nav.id),
      Link.new("offers", edit_link.id, i_edit.id),
      Link.new("requests", edit_link.id, op_edit.id),
      Link.new("offers", save.id, i_save.id),
      Link.new("requests", save.id, op_save.id),
      Link.new("offers", vets_link.id, i_vets.id),
      Link.new("offers", help.id, i_help.id),
      Link.new("matches", op_edit.id, op_pattern.id, %{"heuristic" => true}),
      Link.new("exposes", init.id, op_pattern.id),
      Link.new("exposes", process.id, op_save.id),
      Link.new("leads_to", i_edit.id, edit.id, unspecified),
      Link.new("leads_to", i_save.id, owners.id, %{"outcomes" => ["ok"]}),
      Link.new("leads_to", i_save.id, edit.id, %{"outcomes" => ["error"], "heuristic" => true}),
      Link.new("leads_to", i_vets.id, vets.id, unspecified)
    ]

    {elements, links}
  end

  defp groups, do: apply(SdmapUml.Ui, :groups, Tuple.to_list(map()))

  defp group(name), do: Enum.find(groups(), &(&1.name == name))

  test "groups screens and shared areas by the folder of their keys" do
    assert for(g <- groups(), do: {g.artifact_name, g.name}) == [
             {"app 1.0", "templates/fragments"},
             {"app 1.0", "templates/owners"},
             {"app 1.0", "templates/vets"}
           ]

    assert for(m <- group("templates/owners").members, do: m.name) == ["Edit owner", "Owners"]
  end

  test "draws a shared area once, with its offers, and marks the screens that include it" do
    owners = group("templates/owners")

    assert for(s <- owners.states, do: {s.name, s.includes, s.group}) == [
             {"Edit owner", ["nav"], nil},
             {"Owners", ["nav"], nil},
             {"nav", [], "templates/fragments"},
             {"Vets", [], "templates/vets"}
           ]

    names = Map.new(owners.states, &{&1.id, &1.name})

    assert for(t <- owners.transitions, do: {names[t.from], names[t.to], t.label}) == [
             {"Edit owner", "Edit owner", "Save · error"},
             {"Edit owner", "Owners", "Save · ok"},
             {"Owners", "Edit owner", "Edit"},
             {"nav", "Vets", "Vets"}
           ]
  end

  test "writes the flow as a Mermaid state diagram" do
    assert SdmapUml.Ui.mermaid(group("templates/owners")) == """
           stateDiagram-v2
             state "«screen»<br/>Edit owner<br/>+ nav<br/>#9888; 2" as s0
             state "«screen»<br/>Owners<br/>+ nav" as s1
             state "«area»<br/>nav<br/>in templates/fragments" as s2
             state "«screen»<br/>Vets<br/>in templates/vets" as s3
             s0 --> s0 : Save #183; error
             s0 --> s1 : Save #183; ok
             s1 --> s0 : Edit
             s2 --> s3 : Vets
           """
  end

  test "lists the structure in source order and the diagnostics of inner areas" do
    [edit, owners] = group("templates/owners").members

    assert [%{name: "form owner", type: "area", children: [field, save]}] = edit.structure
    assert %{name: "field lastName", label: "Last name", offers: []} = field
    assert %{name: "button save", offers: ["POST /owners/1/edit"]} = save

    assert for(d <- edit.diagnostics, do: d["code"]) == [
             "unresolved_address",
             "script_not_analyzed"
           ]

    assert [%{name: "link Help", repeated: true}, %{name: "link Edit", conditional: true}] =
             owners.structure
  end

  test "describes each interaction: offers, requests, the code serving them and outcomes" do
    by_address = Map.new(group("templates/owners").interactions, &{&1.address, &1})
    assert Map.keys(by_address) == ["GET /help", "GET /owners/1/edit", "POST /owners/1/edit"]

    assert %{offered_at: ["Owners › link Help"], requests: [], outcomes: []} =
             by_address["GET /help"]

    assert %{
             requests: [
               %{
                 technology: "http",
                 namespace: "app",
                 address: "GET /owners/1/edit",
                 served_by: [%{name: "OwnerController.initEdit()", heuristic: true}]
               }
             ],
             outcomes: [
               %{
                 name: "unspecified",
                 heuristic: true,
                 leads_to: [%{name: "Edit owner", heuristic: true}]
               }
             ]
           } = by_address["GET /owners/1/edit"]

    assert %{
             requests: [
               %{served_by: [%{name: "OwnerController.processEdit()", heuristic: false}]}
             ],
             outcomes: [
               %{name: "error", leads_to: [%{name: "Edit owner", heuristic: true}]},
               %{name: "ok", leads_to: [%{name: "Owners", heuristic: false}]}
             ]
           } = by_address["POST /owners/1/edit"]

    # The shared area's offers belong to the group of the area.
    assert [%{address: "GET /vets", offered_at: ["nav › link Vets"]}] =
             group("templates/fragments").interactions
  end

  test "an interaction is offered at the kind and label of an element named otherwise" do
    {elements, links} = map()

    elements =
      Enum.map(elements, fn
        %{key: "templates/owners/list.html > link Help"} = e ->
          put_in(e.attributes["ui"]["label"], "Get help")

        e ->
          e
      end)

    owners = Enum.find(SdmapUml.Ui.groups(elements, links), &(&1.name == "templates/owners"))
    by_address = Map.new(owners.interactions, &{&1.address, &1})

    assert by_address["GET /help"].offered_at == ["Owners › link “Get help”"]
    # Without a text, the message key stands in for it.
    elements =
      Enum.map(elements, fn
        %{key: "templates/owners/list.html > link Help"} = e ->
          update_in(
            e.attributes["ui"],
            &(&1 |> Map.delete("label") |> Map.put("label_key", "help.link"))
          )

        e ->
          e
      end)

    keyed = Enum.find(SdmapUml.Ui.groups(elements, links), &(&1.name == "templates/owners"))

    assert [%{address: "GET /help", offered_at: ["Owners › link “help.link”"]} | _] =
             keyed.interactions

    list = Enum.find(keyed.members, &(&1.name == "Owners"))
    assert [%{name: "link Help", label: "help.link"} | _] = list.structure

    # A local name that ends with the label stays as it is.
    assert by_address["POST /owners/1/edit"].offered_at == ["Edit owner › button save"]
  end

  test "a map without screens has no groups" do
    assert SdmapUml.Ui.groups([Element.new("artifact", "app", "app")], []) == []
  end

  property "the groups do not depend on the order of elements and links" do
    {elements, links} = map()
    expected = SdmapUml.Ui.groups(elements, links)

    check all(seed <- integer(), max_runs: 25) do
      shuffle = fn list -> Enum.sort_by(list, &:erlang.phash2({&1, seed})) end
      assert SdmapUml.Ui.groups(shuffle.(elements), shuffle.(links)) == expected
    end
  end
end
