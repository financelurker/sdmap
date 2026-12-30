# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapUml.GapsTest do
  # Counts function calls, so nothing else may run.
  use ExUnit.Case, async: false

  import SdmapUml.TestHelper

  alias SdmapSdk.Link
  alias SdmapUml.{Gaps, Sequence}

  Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

  doctest Gaps

  defp gap(line, detail),
    do: %{"code" => "unresolved_sql", "analyzer" => "x", "line" => line, "detail" => detail}

  # GET /orders reaches Controller.get(), which calls Repo.find(); of that and of
  # its class something is not known.
  defp app do
    artifact = element("artifact", "app.jar", name: "app")
    with_gaps = fn gaps -> %{"diagnostics" => gaps} end

    controller = element("unit", "p.Controller", name: "Controller", parent: artifact.id)

    repo =
      element("unit", "p.Repo",
        name: "Repo",
        parent: artifact.id,
        attributes: with_gaps.([%{"code" => "limit_exceeded", "analyzer" => "x"}])
      )

    get = element("function", "p.Controller#get()", name: "get()", parent: controller.id)

    find =
      element("function", "p.Repo#find()",
        name: "find()",
        parent: repo.id,
        attributes: with_gaps.([gap(4, "the SQL is not known"), gap(9, "the SQL is not known")])
      )

    bean = element("component", "p.Repo", name: "Repo", parent: artifact.id)

    endpoint =
      element("operation", "http - GET /orders", name: "GET /orders", parent: artifact.id)

    links = [
      Link.new("exposes", get.id, endpoint.id),
      Link.new("calls", get.id, find.id, %{"order" => 0}),
      Link.new("represents", bean.id, repo.id)
    ]

    {[artifact, controller, repo, get, find, bean, endpoint], links}
  end

  test "a gap of a method is told at its class and bean, one of a class at its methods" do
    {elements, links} = app()
    keys = Map.new(elements, &{&1.id, {&1.type, &1.key}})
    told = for {id, texts} <- Gaps.at_elements(elements, links), into: %{}, do: {keys[id], texts}
    sql = "lines 4, 9: the SQL is not known"

    assert told == %{
             {"unit", "p.Repo"} => ["limit exceeded", "find: " <> sql],
             {"component", "p.Repo"} => ["limit exceeded", "find: " <> sql],
             {"function", "p.Repo#find()"} => [sql, "Repo: limit exceeded"]
           }

    assert Gaps.at_elements(Enum.reverse(elements), Enum.reverse(links)) ==
             Gaps.at_elements(elements, links)

    assert Gaps.at_elements([], links) == %{}
  end

  test "a sequence has a note where the map does not know what a method does" do
    {elements, links} = app()
    [entry] = Sequence.entry_points(elements, links)
    by_id = Map.new(elements, &{&1.id, &1})

    text =
      Sequence.mermaid(
        entry,
        2,
        by_id,
        Sequence.calls(links),
        %{},
        %{},
        %{},
        Sequence.aspects(elements, links)
      )

    lines = text |> String.split("\n", trim: true) |> Enum.map(&String.trim/1)

    assert ["p1->>p2: find#40;#41;", "Note right of p2: lines 4, 9: the SQL is not known" | _] =
             Enum.drop_while(lines, &(&1 != "p1->>p2: find#40;#41;"))
  end

  test "the libraries that a class calls are one note, a single call stands for itself" do
    {elements, links} = app()
    call = &Map.put(gap(&1, "calls it"), "library", &2)

    told = fn calls ->
      elements =
        for e <- elements,
            do: if(e.name == "find()", do: put_in(e.attributes["diagnostics"], calls), else: e)

      repo = Enum.find(elements, &(&1.type == "unit" and &1.name == "Repo"))
      Gaps.at_elements(elements, links)[repo.id]
    end

    assert told.([call.(3, "org.a")]) == ["limit exceeded", "find: line 3: calls it"]

    assert told.([call.(3, "org.b"), call.(5, "org.a"), call.(7, "org.a"), gap(9, "no SQL")]) == [
             "limit exceeded",
             "find: line 9: no SQL",
             {"2 libraries with unknown effects: org.a, org.b (3 calls)",
              ["find: lines 3, 5, 7: calls it"]}
           ]
  end

  test "the work for the notes grows with them" do
    count = fn n ->
      calls = for i <- 1..n, do: Map.put(gap(i, "calls #{i}"), "library", "org.a#{rem(i, 50)}")
      class = element("unit", "p.A", name: "A", attributes: %{"diagnostics" => calls})
      SdmapTest.CallCount.total(Gaps, fn -> Gaps.at_elements([class], []) end)
    end

    [once, twice] = Enum.map([1_000, 2_000], count)
    assert twice < 2.2 * once
  end
end
