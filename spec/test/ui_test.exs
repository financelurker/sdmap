# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmapSpec.UiTest do
  use ExUnit.Case, async: true

  alias SdmapSpec.{Contract, Id}

  @source "app"
  @classes "BOOT-INF/classes/"

  # A small pet clinic: three screens that include one navigation bar, an
  # edit form with a field and a button, the interactions they offer, and
  # the information they carry and present down to a table's column.
  defp elements do
    edit = "templates/owners/createOrUpdateOwnerForm.html"
    details = "templates/owners/ownerDetails.html"
    find = "templates/owners/findOwners.html"
    nav = "templates/fragments/layout.html > nav"
    form = edit <> " > form owner"

    [
      el(:artifact, "artifact", "petclinic.jar", nil, %{}),
      el(:edit_template, "template", edit, :artifact, %{"path" => @classes <> edit}),
      el(:details_template, "template", details, :artifact, %{"path" => @classes <> details}),
      el(:edit, "screen", edit, :artifact, %{
        "ui" => %{"kind" => "page", "location" => location(edit, 1, 1)},
        "embedded_code" => [
          %{
            "language" => "js",
            "kind" => "external_script",
            "path" => @classes <> edit,
            "offset" => 120,
            "length" => 31,
            "line" => 5,
            "column" => 5,
            "src" => "https://cdn.example.com/lib.js"
          },
          %{
            "language" => "js",
            "kind" => "script",
            "path" => @classes <> edit,
            "offset" => 900,
            "length" => 42,
            "line" => 40,
            "column" => 11
          }
        ],
        "diagnostics" => [
          %{
            "code" => "external_resource",
            "analyzer" => "html",
            "path" => @classes <> edit,
            "line" => 5,
            "column" => 5
          },
          %{
            "code" => "script_not_analyzed",
            "analyzer" => "html",
            "path" => @classes <> edit,
            "line" => 40,
            "column" => 3
          }
        ]
      }),
      el(:details, "screen", details, :artifact, %{
        "ui" => %{"kind" => "page", "label" => "Owner Information"}
      }),
      el(:find, "screen", find, :artifact, %{"ui" => %{"kind" => "page"}}),
      el(:nav, "area", nav, :artifact, %{"ui" => %{"kind" => "navigation"}}),
      el(:find_link, "ui_element", nav <> " > link Find owners", :nav, %{
        "ui" => %{"kind" => "link", "label_key" => "findOwners", "source_order" => 0}
      }),
      el(:form, "area", form, :edit, %{"ui" => %{"kind" => "form", "source_order" => 0}}),
      el(:last_name, "ui_element", form <> " > field lastName", :form, %{
        "ui" => %{"kind" => "field", "label" => "Last Name", "source_order" => 0}
      }),
      el(:save, "ui_element", form <> " > button 1", :form, %{
        "ui" => %{
          "kind" => "button",
          "label" => "Update Owner",
          "source_order" => 1,
          "conditional" => true
        },
        "embedded_code" => [
          %{
            "language" => "js",
            "kind" => "handler",
            "attribute" => "onclick",
            "path" => @classes <> edit,
            "offset" => 700,
            "length" => 18,
            "line" => 31,
            "column" => 24
          }
        ]
      }),
      el(:owner, "unit", "org.example.Owner", :artifact, %{}),
      el(:controller, "function", "OwnerController#processUpdateOwnerForm", :artifact, %{}),
      el(:it, "function", "EditOwnerIT#saves", :artifact, %{}),
      contract(:operation, "operation", "call", "http", nil, "POST /owners/{}/edit", %{}),
      contract(:owners_table, "dataset", "data", "sql", "petclinic", "owners", %{}),
      contract(
        :save_owner,
        "interaction",
        "interaction",
        "web",
        "petclinic",
        "POST /owners/{}/edit",
        %{
          "outcomes" => [
            %{
              "name" => "error",
              "feedback" => [%{"kind" => "validation", "side" => "backend", "heuristic" => true}],
              "heuristic" => true
            },
            %{"name" => "ok"}
          ]
        }
      ),
      contract(
        :find_owners,
        "interaction",
        "interaction",
        "web",
        "petclinic",
        "GET /owners/find",
        %{
          "outcomes" => [%{"name" => "ok"}]
        }
      )
    ]
  end

  defp links do
    [
      {:save, "offers", :save_owner, %{}},
      {:save, "requests", :operation, %{}},
      {:controller, "exposes", :operation, %{}},
      {:it, "uses", :save_owner, %{}},
      {:save_owner, "leads_to", :details, %{"outcomes" => ["ok"]}},
      {:save_owner, "leads_to", :edit, %{"outcomes" => ["error"], "heuristic" => true}},
      {:find_link, "offers", :find_owners, %{}},
      {:find_owners, "leads_to", :find, %{"outcomes" => ["ok"]}},
      {:edit, "includes", :nav, %{}},
      {:details, "includes", :nav, %{}},
      {:find, "includes", :nav, %{"conditional" => true}},
      {:edit, "represents", :edit_template, %{}},
      {:details, "represents", :details_template, %{}},
      {:save_owner, "carries", :owner,
       %{
         "name" => "owner",
         "input" => ["firstName", "lastName"],
         "output" => ["firstName", "lastName", "pets.name"],
         "heuristic" => true
       }},
      {:last_name, "presents", :owner, %{"edits" => ["lastName"], "shows" => ["lastName"]}},
      {:details, "presents", :owner,
       %{"shows" => ["address", "lastName", "pets.name"], "heuristic" => true}},
      {:owner, "maps", :owners_table,
       %{"fields" => [%{"field" => "lastName", "column" => "last_name"}]}}
    ]
  end

  defp location(file, line, column),
    do: %{"path" => @classes <> file, "line" => line, "column" => column}

  defp el(name, type, key, parent, attributes),
    do:
      {name,
       %{
         "type" => type,
         "key" => key,
         "parent" => parent,
         "attributes" => attributes,
         "layers" => ["ui"]
       }}

  defp el_of(type, key, attributes), do: elem(el(nil, type, key, :artifact, attributes), 1)

  defp contract(name, type, concept, technology, namespace, address, attributes) do
    attributes =
      Map.put(attributes, "contract", Contract.attribute(concept, technology, namespace, address))

    el(name, type, Contract.key(technology, namespace, address), :artifact, attributes)
  end

  defp id(type, key), do: Id.element_id(type, @source, key)

  # Builds a map from the elements and links above, after `change` has
  # had its way with them, in the documented order.
  defp map(change \\ & &1) do
    {elements, links} = change.({elements(), links()})
    ids = Map.new(elements, fn {name, e} -> {name, id(e["type"], e["key"])} end)

    elements =
      for {_name, e} <- elements do
        Map.merge(e, %{
          "id" => id(e["type"], e["key"]),
          "name" => e["key"],
          "source" => @source,
          "parent" => e["parent"] && Map.fetch!(ids, e["parent"])
        })
      end

    links =
      for {from, type, to, attributes} <- links,
          do: %{
            "type" => type,
            "from" => Map.fetch!(ids, from),
            "to" => Map.fetch!(ids, to),
            "attributes" => attributes
          }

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
      "elements" => Enum.sort_by(elements, & &1["id"]),
      "links" => Enum.sort_by(links, &{&1["from"], &1["type"], &1["to"]})
    }
  end

  defp errors(change) do
    case SdmapSpec.validate(:map, map(change)) do
      :ok -> []
      {:error, errors} -> Enum.map(errors, &elem(&1, 1))
    end
  end

  defp update_element(name, fun) do
    fn {elements, links} ->
      {Enum.map(elements, fn {n, e} -> if n == name, do: {n, fun.(e)}, else: {n, e} end), links}
    end
  end

  defp put_attribute(name, key, value),
    do: update_element(name, &put_in(&1, ["attributes", key], value))

  defp add_link(from, type, to, attributes \\ %{}),
    do: fn {elements, links} -> {elements, [{from, type, to, attributes} | links]} end

  defp replace_link(old, new) do
    fn {elements, links} -> {elements, Enum.map(links, &if(&1 == old, do: new, else: &1))} end
  end

  test "a map of screens, areas, UI elements and the interactions they offer is valid" do
    assert SdmapSpec.validate(:map, map()) == :ok
  end

  describe "links" do
    test "the fragments of a document all represent its file; screens do not" do
      layout = "templates/fragments/layout.html"

      fragments = fn {elements, links} ->
        {[
           {:layout_template, el_of("template", layout, %{"path" => @classes <> layout})},
           {:menu, el_of("area", layout <> " > menuItem", %{"ui" => %{"kind" => "fragment"}})}
           | elements
         ],
         [
           {:nav, "represents", :layout_template, %{}},
           {:menu, "represents", :layout_template, %{}} | links
         ]}
      end

      assert errors(fragments) == []

      assert "is already represented by another element" in errors(
               add_link(:details, "represents", :edit_template)
             )
    end

    test "offers leads from the structure or from code to an interaction" do
      assert errors(add_link(:it, "offers", :find_owners)) == []
      assert errors(add_link(:nav, "offers", :find_owners)) == []

      assert errors(add_link(:operation, "offers", :find_owners)) == [
               "must lead from a screen, an area, a ui_element or a function",
               "must lead from an element that is not a contract"
             ]

      assert errors(add_link(:artifact, "offers", :find_owners)) ==
               ["must lead from a screen, an area, a ui_element or a function"]

      assert errors(add_link(:save, "offers", :operation)) ==
               ["must lead to a contract of the concept interaction"]
    end

    test "offers may say how the element starts the interaction" do
      hints = %{
        "event" => "click",
        "target" => "#visits",
        "swap" => "outerHTML",
        "heuristic" => true
      }

      assert errors(add_link(:nav, "offers", :find_owners, hints)) == []
      assert errors(add_link(:nav, "offers", :find_owners, %{"code" => "x()"})) != []
      assert errors(add_link(:nav, "offers", :find_owners, %{"event" => ""})) != []
    end

    test "uses leads from anything but a contract to an interaction" do
      assert errors(add_link(:artifact, "uses", :find_owners)) == []

      assert errors(add_link(:it, "uses", :operation)) == [
               "must lead to a contract of the concept interaction"
             ]
    end

    test "includes leads from a screen or area to an area, never in a circle" do
      assert errors(add_link(:form, "includes", :nav)) == []

      assert errors(add_link(:edit, "includes", :details)) == [
               "must lead from a screen or an area to an area"
             ]

      assert errors(add_link(:save, "includes", :nav)) == [
               "must lead from a screen or an area to an area"
             ]

      circle = fn m ->
        m |> add_link(:nav, "includes", :form).() |> add_link(:form, "includes", :nav).()
      end

      assert errors(circle) == List.duplicate("must not lead in a circle of includes links", 2)

      assert errors(add_link(:nav, "includes", :nav)) == [
               "must not lead in a circle of includes links"
             ]

      assert errors(add_link(:form, "includes", :nav, %{"heuristic" => true})) |> length() == 1
    end

    test "leads_to leads from an interaction to a screen or area, for outcomes it has" do
      assert errors(add_link(:find_owners, "leads_to", :nav, %{"outcomes" => ["ok"]})) == []

      assert errors(add_link(:find_owners, "leads_to", :save, %{"outcomes" => ["ok"]})) ==
               ["must lead from an interaction to a screen or an area"]

      assert errors(add_link(:operation, "leads_to", :find, %{"outcomes" => ["ok"]})) ==
               ["must lead from an interaction to a screen or an area"]

      assert errors(add_link(:find_owners, "leads_to", :edit, %{"outcomes" => ["cancelled"]})) ==
               ["must name an outcome of the interaction"]

      assert errors(
               replace_link(
                 {:save_owner, "leads_to", :edit,
                  %{"outcomes" => ["error"], "heuristic" => true}},
                 {:save_owner, "leads_to", :edit, %{"outcomes" => ["ok", "error"]}}
               )
             ) == ["must be sorted"]

      assert errors(add_link(:find_owners, "leads_to", :edit, %{})) |> length() == 1

      assert errors(add_link(:find_owners, "leads_to", :edit, %{"outcomes" => ["OK"]}))
             |> length() == 1
    end
  end

  describe "information" do
    test "an interaction carries classes or data types with the fields it takes and gives" do
      assert errors(add_link(:find_owners, "carries", :owner, %{"input" => ["lastName"]})) == []
      assert errors(add_link(:find_owners, "carries", :owner, %{"output" => []})) == []

      assert errors(add_link(:find_owners, "carries", :owner, %{"name" => "owner"})) ==
               ["must have input or output"]

      assert errors(add_link(:find_owners, "carries", :owner, %{"role" => "request"})) ==
               ["must have input or output, not a role, from an interaction"]

      assert errors(add_link(:find_owners, "carries", :details, %{"input" => ["lastName"]})) ==
               [
                 "must lead from an operation, a channel or an interaction to a unit or a data_type, or from a dataset to a data_type"
               ]

      # An operation carries a class with a role, not with fields.
      assert errors(add_link(:operation, "carries", :owner, %{"input" => ["lastName"]})) == [
               "must have a role (request or response or both) from an operation"
             ]
    end

    test "role, input and output do not mix, and field paths are sorted, each once" do
      both = %{"role" => "request", "input" => ["lastName"]}
      assert errors(add_link(:find_owners, "carries", :owner, both)) |> length() == 1

      assert errors(add_link(:find_owners, "carries", :owner, %{"input" => ["b", "a"]})) ==
               ["must be sorted"]

      assert errors(add_link(:find_owners, "carries", :owner, %{"input" => ["a", "a"]}))
             |> length() == 1

      for bad <- ["", "last name", "pets..name", ".name", "name."] do
        assert errors(add_link(:find_owners, "carries", :owner, %{"input" => [bad]}))
               |> length() == 1,
               bad
      end
    end

    test "presents leads from the structure to a class or data type, naming fields" do
      assert errors(add_link(:form, "presents", :owner, %{"edits" => ["firstName"]})) == []

      assert errors(add_link(:form, "presents", :owner, %{"shows" => [], "edits" => []})) ==
               ["must name a field in edits or errors or shows or have object_errors"]

      assert errors(add_link(:form, "presents", :owner, %{})) ==
               ["must name a field in edits or errors or shows or have object_errors"]

      # The errors of the object as a whole name no field.
      assert errors(add_link(:form, "presents", :owner, %{"object_errors" => "all"})) == []
      assert errors(add_link(:form, "presents", :owner, %{"object_errors" => "global"})) == []
      assert errors(add_link(:form, "presents", :owner, %{"object_errors" => "some"})) != []

      assert errors(add_link(:controller, "presents", :owner, %{"shows" => ["lastName"]})) ==
               ["must lead from a screen, an area or a ui_element to a unit or a data_type"]

      assert errors(add_link(:form, "presents", :owners_table, %{"shows" => ["last_name"]})) ==
               ["must lead from a screen, an area or a ui_element to a unit or a data_type"]

      assert errors(add_link(:form, "presents", :owner, %{"shows" => ["b", "a"]})) ==
               ["must be sorted"]

      # The fields whose validation errors an element shows.
      assert errors(add_link(:form, "presents", :owner, %{"errors" => ["lastName"]})) == []

      assert errors(add_link(:form, "presents", :owner, %{"errors" => ["b", "a"]})) ==
               ["must be sorted"]

      assert errors(add_link(:form, "presents", :owner, %{"shows" => ["a"], "value" => "x"}))
             |> length() == 1

      assert errors(
               add_link(:form, "presents", :owner, %{"shows" => ["a"], "heuristic" => false})
             )
             |> length() == 1
    end
  end

  describe "attributes" do
    test "the outcomes of an interaction are sorted, with sorted feedback" do
      assert errors(
               put_attribute(:find_owners, "outcomes", [%{"name" => "ok"}, %{"name" => "error"}])
             ) ==
               ["must be sorted"]

      feedback = [%{"kind" => "validation"}, %{"kind" => "message", "text" => "Saved"}]

      assert errors(
               put_attribute(:find_owners, "outcomes", [%{"name" => "ok", "feedback" => feedback}])
             ) ==
               ["must be sorted"]

      assert errors(
               put_attribute(:find_owners, "outcomes", [
                 %{"name" => "ok", "feedback" => [%{"side" => "user"}]}
               ])
             )
             |> length() == 2

      assert errors(put_attribute(:find_owners, "outcomes", [])) |> length() == 1
    end

    test "ui, embedded_code and diagnostics belong to the structure" do
      assert errors(put_attribute(:controller, "ui", %{"kind" => "page"})) ==
               ["is only for screens, areas and UI elements"]

      assert errors(
               put_attribute(:save, "diagnostics", [
                 %{"code" => "malformed_markup", "analyzer" => "html"}
               ])
             ) ==
               ["is only for screens and areas"]

      assert errors(
               put_attribute(:form, "diagnostics", [
                 %{"code" => "malformed_markup", "analyzer" => "html"}
               ])
             ) == []
    end

    test "embedded code and diagnostics are sorted" do
      edit = Enum.find(elements(), &(elem(&1, 0) == :edit)) |> elem(1)

      for key <- ["embedded_code", "diagnostics"] do
        reversed = Enum.reverse(edit["attributes"][key])
        assert errors(put_attribute(:edit, key, reversed)) == ["must be sorted"]
      end
    end

    test "embedded code is marked by position, never copied" do
      code = %{
        "language" => "js",
        "kind" => "script",
        "path" => "a.html",
        "offset" => 0,
        "length" => 1,
        "line" => 1,
        "column" => 1
      }

      assert errors(put_attribute(:edit, "embedded_code", [code])) == []

      assert errors(put_attribute(:edit, "embedded_code", [Map.put(code, "code", "alert(1)")]))
             |> length() == 1

      assert errors(put_attribute(:edit, "embedded_code", [Map.delete(code, "offset")]))
             |> length() == 1

      assert errors(put_attribute(:edit, "embedded_code", [%{code | "kind" => "eval"}]))
             |> length() == 1

      assert errors(put_attribute(:edit, "embedded_code", [%{code | "line" => 0}])) |> length() ==
               1
    end

    test "the ui attribute needs a kind and takes only constant labels and positions" do
      assert errors(put_attribute(:find, "ui", %{})) |> length() == 1
      assert errors(put_attribute(:find, "ui", %{"kind" => "Page"})) |> length() == 1

      assert errors(put_attribute(:find, "ui", %{"kind" => "page", "width" => 300})) |> length() ==
               1

      assert errors(put_attribute(:find, "ui", %{"kind" => "page", "conditional" => false}))
             |> length() == 1
    end

    test "the source order ranks the children of one element from 0" do
      assert errors(update_element(:save, &put_in(&1, ["attributes", "ui", "source_order"], 0))) ==
               List.duplicate(
                 "must rank it among the children of its parent, from 0 without gaps or repeats",
                 2
               )

      assert errors(update_element(:save, &put_in(&1, ["attributes", "ui", "source_order"], 2))) ==
               ["must rank it among the children of its parent, from 0 without gaps or repeats"]
    end
  end

  test "an interaction is a contract with the contract id of its address" do
    broken =
      update_element(:find_owners, &put_in(&1, ["attributes", "contract", "concept"], "call"))

    assert "concept must be interaction for this element type" in errors(broken)

    assert errors(update_element(:find_owners, &Map.put(&1, "attributes", %{}))) |> length() == 1
  end
end
