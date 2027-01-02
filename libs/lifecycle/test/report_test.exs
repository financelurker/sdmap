# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapLifecycle.ReportTest do
  use ExUnit.Case, async: true

  alias SdmapLifecycle.{Report, TestMap}
  alias SdmapSdk.{Element, Link}

  @service Element.new("unit", "app", "x.App",
             name: "App",
             attributes: %{"source_file" => "App.java"}
           )
  @run Element.new("function", "app", "x.App#run()", name: "run()", parent: @service.id)

  defp status(name), do: %{"static" => "x.Status##{name}"}
  defp entry(name), do: Element.new("operation", "app", name, name: name)
  defp id(name), do: entry(name).id

  defp dataset(accesses, fields \\ []) do
    usage = %{"accesses" => accesses, "fields" => fields}
    Element.new("dataset", "app", "orders", name: "orders", attributes: %{"usage" => usage})
  end

  defp access(name, kinds, more \\ %{}),
    do: Map.merge(%{"entry" => id(name), "operations" => kinds}, more)

  defp change(name, from, to, more \\ %{}),
    do: Map.merge(%{"entry" => id(name), "from" => from, "to" => to}, more)

  defp because(reason, more),
    do: Map.merge(%{"reason" => reason, "at" => %{"function" => @run.id, "line" => 7}}, more)

  # What an entry needs of the field: `needs` by the name of the entry.
  defp needing(orders, needs) do
    for {name, needs} <- needs do
      needs = for need <- needs, do: Map.put(need, "dataset", orders.id)
      Link.new("exposes", @run.id, id(name), %{"runs_after" => needs})
    end
  end

  defp report(element, orders, names, links \\ []) do
    by_id = Map.new([orders, @service, @run | Enum.map(names, &entry/1)], &{&1.id, &1})

    for section <- Report.sections(element, Report.access(by_id, links)) do
      {section.title, Report.lines(section.items, & &1, & &1.name)}
    end
  end

  test "a dataset tells its accesses in words, writes first" do
    stays = %{"stays" => %{"function" => @run.id, "line" => 9}}

    orders =
      dataset([
        access("GET", ["read"]),
        access("DELETE", ["delete"], because("rejected", %{"runs" => "possible"})),
        access("SQL", []),
        access("PUT", ["update"], %{"runs" => "possible"}),
        access("POST", ["create", "update"], stays),
        access("GET", ["delete"], because("rejected", Map.put(stays, "runs", "possible")))
      ])

    assert report(orders, orders, ~w(GET DELETE SQL PUT POST)) == [
             {"accesses",
              [
                "- create or update: POST (stays even if an error follows, App.java:9)",
                "- update: PUT (possible)",
                "- delete: DELETE (possible: an error always follows, App.java:7)",
                "- delete: GET (possible: an error always follows, App.java:7; what was written stays)",
                "- read: GET",
                "- writes, kind not known: SQL"
              ]}
           ]
  end

  test "a dataset says that more triggers may access it" do
    note = fn usage ->
      orders = put_in(dataset([]).attributes["usage"], usage)

      for s <- Report.sections(orders, Report.access(%{id("GET") => entry("GET")}, [])),
          do: {s.title, Enum.map(s.items, & &1.text), s.note}
    end

    more = "incomplete: more triggers may access it"
    read = %{"accesses" => [access("GET", ["read"])]}
    assert note.(%{"more" => true}) == [{"accesses", [more], nil}]
    assert note.(Map.put(read, "more", true)) == [{"accesses", ["read"], more}]
    field = %{"field" => "status", "more" => true}

    assert note.(Map.put(read, "fields", [field])) == [
             {"accesses", ["read"], nil},
             {"values of status", ["incomplete: more triggers may ask for it or set it"], nil}
           ]
  end

  test "a field tells its changes, needs and what is open" do
    fields = [
      %{
        "field" => "status",
        "changes" => [
          change("DELETE", status("NEW"), %{"absent" => true}),
          change("POST", %{"absent" => true}, status("NEW")),
          change("POST", %{"any" => true, "except" => [status("PAID")]}, status("NEW")),
          change("PAY", status("NEW"), %{"unknown" => true})
        ],
        "needs" => [
          %{"entry" => id("PAY"), "in" => [status("NEW")]},
          %{"entry" => id("SHIP"), "in" => [status("PAID")]},
          %{"entry" => id("GET"), "not_in" => [%{"constant" => "null"}]}
        ],
        "open" => [
          because("unsaved", %{"entry" => id("SHIP"), "sets" => [status("SHIPPED")]}),
          because("unsaved", %{"entry" => id("POST"), "sets" => [status("PAID")]}),
          because("loop", %{
            "entry" => id("JOB"),
            "asks" => [status("NEW")],
            "sets" => [status("PAID")]
          })
        ]
      }
    ]

    orders = dataset([access("SHIP", ["read"]), access("POST", ["create"])], fields)

    assert report(orders, orders, ~w(DELETE POST PAY SHIP GET JOB)) == [
             {"accesses",
              [
                "- create: POST",
                "- read: SHIP",
                "  - sets status to SHIPPED, but no save of this value was found, App.java:7"
              ]},
             {"values of status",
              [
                "- (new) → NEW: POST",
                "- any but PAID → NEW: POST",
                "- NEW → (not known): PAY",
                "- NEW → (deleted): DELETE",
                "- needs PAID: SHIP",
                "  - sets SHIPPED on the object, but no save of this value was found, App.java:7",
                "- needs any but null: GET",
                "- sets PAID on the object, but no save of this value was found, App.java:7: POST",
                "- asks for NEW, sets PAID: JOB (in a loop, App.java:7)"
              ]}
           ]
  end

  test "a value that several constants stand for names them, one that no code names is left out" do
    paid = %{"static" => "x.Status#PAID", "same" => ["x.Status#SETTLED"]}

    fields = [
      %{"field" => "status", "changes" => [change("POST", %{"absent" => true}, paid)]},
      %{
        "field" => "type",
        "open" => [%{"entry" => id("POST"), "sets" => [%{"unknown" => true}]}]
      },
      %{"field" => "kind", "more" => true}
    ]

    orders = dataset([access("POST", ["create"])], fields)

    assert [
             _,
             {"values of status", ["- (new) → PAID or SETTLED: POST"]},
             {"values of kind", _},
             others
           ] =
             report(orders, orders, ["POST"])

    assert others == {"other values", ["- not listed, as the code names none: type"]}
  end

  test "many entries of which the same holds are one line" do
    many = for n <- 1..7, do: "E#{n}"
    in_loop = &because("loop", %{"entry" => id(&1), "sets" => [status("PAID")]})

    changes =
      for(n <- many, do: change(n, status("NEW"), status("PAID"))) ++
        for(n <- Enum.take(many, 5), do: change(n, status("NEW"), status("LOST"))) ++
        [change("E8", status("NEW"), status("PAID"), %{"runs" => "possible"})]

    fields = [%{"field" => "status", "changes" => changes, "open" => Enum.map(many, in_loop)}]
    reads = for n <- many, do: access(n, ["read"])
    stays = %{"stays" => %{"function" => @run.id, "line" => 9}}
    creates = [access("E1", ["create"], stays) | Enum.map(many, &access(&1, ["create"]))]
    orders = dataset(reads ++ creates, fields)
    by_id = Map.new([orders, @service, @run | Enum.map(["E8" | many], &entry/1)], &{&1.id, &1})
    [%{items: accesses}, %{items: items}] = Report.sections(orders, Report.access(by_id, []))

    few = for n <- 1..5, do: "- NEW → LOST: E#{n}"
    alone = "- NEW → PAID: E8 (possible)"
    all = for n <- many, do: "  - " <> n

    # That a write stays is a line of its own.
    assert Report.lines(accesses, & &1, & &1.name) ==
             ["- create" | all] ++
               ["- create: E1 (stays even if an error follows, App.java:9)", "- read" | all]

    place = "(in a loop, App.java:7)"

    assert Report.lines(items, & &1, & &1.name) ==
             few ++ ["- NEW → PAID" | all] ++ [alone, "- sets PAID " <> place | all]

    first = Enum.take(all, 3) ++ ["  - … and 4 more, list them with --all"]

    assert items |> Report.brief("--all") |> Report.lines(& &1, & &1.name) ==
             few ++ ["- NEW → PAID" | first] ++ [alone, "- sets PAID " <> place | first]
  end

  # A save is there in both, but it does not store the value.
  test "a value that no save stores is told as such, whatever else is saved" do
    pay = [{:find, :a}, {:set, :a, "PAID"}, {:save, :a}]

    for {steps, opts} <- [
          {pay, [status: %{"written_on" => ["create"]}]},
          {[{:find, :a}, {:save, :a}, {:set, :a, "PAID"}], []}
        ] do
      {elements, links} = %{main: steps} |> TestMap.map(opts) |> TestMap.evaluate()
      by_id = Map.new(elements, &{&1.id, &1})
      orders = Enum.find(elements, &(&1.name == "orders"))
      sections = Report.sections(orders, Report.access(by_id, links))
      lines = Enum.flat_map(sections, &Report.lines(&1.items, fn t -> t end, fn e -> e.name end))

      assert "- update: POST /main" in lines

      assert Enum.any?(
               lines,
               &(&1 =~ "sets PAID on the object, but no save of this value was found")
             )
    end
  end

  test "an entry runs after those that bring about what it needs, and what they need" do
    fields = [
      %{
        "field" => "status",
        "changes" => [
          change("POST", %{"absent" => true}, status("NEW")),
          change("PAY", status("NEW"), status("PAID")),
          change("IMPORT", %{"any" => true}, %{"unknown" => true}),
          change("DELETE", status("PAID"), %{"absent" => true})
        ],
        "open" => [because("unsaved", %{"entry" => id("SHIP"), "sets" => [status("SHIPPED")]})]
      }
    ]

    orders = dataset([access("POST", ["create"]), access("PAY", ["update"])], fields)
    is = &%{"field" => "status", "in" => [status(&1)]}

    links =
      needing(orders, %{
        "PAY" => [is.("NEW")],
        "SHIP" => [is.("PAID")],
        "CLOSE" => [is.("SHIPPED")],
        "GET" => [%{}],
        "OPEN" => [%{"field" => "status", "not_in" => [status("NEW")]}]
      })

    names = ~w(POST PAY IMPORT DELETE SHIP CLOSE GET OPEN)
    after_it = fn name -> report(entry(name), orders, names, links) end

    assert after_it.("GET") == [{"runs after", ["- orders exists: POST"]}]
    assert after_it.("POST") == []

    assert after_it.("SHIP") == [
             {"runs after",
              [
                "- orders.status = PAID, by one of",
                "  - PAY",
                "    - orders.status = NEW, by one of",
                "      - POST",
                "      - IMPORT (sets a value that is not known)",
                "  - IMPORT (sets a value that is not known)"
              ]}
           ]

    assert [{_, ["- orders.status = SHIPPED, by one of", ship | _]}] = after_it.("CLOSE")
    assert ship == "  - SHIP (but no save of this value was found, App.java:7)"
    assert [{_, ["- orders.status is not NEW, by one of", "  - PAY" | _]}] = after_it.("OPEN")
  end

  test "a value that no entry sets, one that only some code needs, and a circle" do
    fields = [
      %{
        "field" => "status",
        "changes" => [
          change("A", status("B"), status("A")),
          change("B", status("A"), status("B"))
        ]
      }
    ]

    orders = dataset([access("A", ["update"])], fields)
    is = &%{"field" => "status", "in" => [status(&1)]}
    links = needing(orders, %{"A" => [is.("B")], "B" => [is.("A")], "C" => [is.("C"), %{}]})

    links = [
      Link.new("exposes", @service.id, id("C"), %{
        "runs_after" => [Map.put(is.("C"), "dataset", orders.id)]
      })
      | links
    ]

    assert report(entry("A"), orders, ~w(A B C), links) == [
             {"runs after", ["- orders.status = B: B", "  - orders.status = A: A (repeated)"]}
           ]

    assert report(entry("C"), orders, ~w(A B C), links) == [
             {"runs after",
              [
                "- orders exists: no entry in the map creates it (possible)",
                "- orders.status = C: no entry in the map sets it"
              ]}
           ]

    half = Element.new("artifact", "s", "artifact", attributes: %{"unread" => "incomplete"})
    by_id = Map.new([half, orders | Enum.map(~w(A B C), &entry/1)], &{&1.id, &1})
    [section] = Report.sections(entry("C"), Report.access(by_id, links))

    assert "- orders.status = C: possibly no entry in the map sets it" in Report.lines(
             section.items,
             & &1,
             & &1.name
           )
  end

  test "the way back is bounded, and says what it leaves out" do
    names = for n <- 10..40, do: "E#{n}"

    fields = [
      %{
        "field" => "status",
        "changes" => for(n <- names, do: change(n, %{"any" => true}, status("NEW")))
      }
    ]

    orders = dataset([access("E10", ["update"])], fields)
    links = needing(orders, %{"GO" => [%{"field" => "status", "in" => [status("NEW")]}]})

    assert [{_, [_ | setting]}] = report(entry("GO"), orders, ["GO" | names], links)
    assert length(setting) == 6
    assert List.last(setting) == "  - … and 26 more"

    many = for n <- 1..30, do: %{"field" => "f#{n}", "in" => [status("X")]}

    assert [{_, lines}] =
             report(entry("GO"), orders, ["GO" | names], needing(orders, %{"GO" => many}))

    assert length(lines) == 21
    assert List.last(lines) == "- … and 10 more"
  end
end
