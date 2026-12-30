# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.ForeignEntitiesTest do
  use ExUnit.Case, async: false

  import SdmapSpring.TestHelper, only: [modules: 0]

  alias SdmapSdk.{Element, Link}
  alias SdmapSpec.Contract
  alias SdmapSpring.{Analyzer, ForeignEntities}

  Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

  @member "io.sdmap.modules.core.Member"
  @web "io.sdmap.modules.web."

  defp table(source, namespace, address) do
    Element.new("dataset", source, Contract.key("sql", namespace, address),
      name: address,
      attributes: %{"contract" => Contract.attribute("data", "sql", namespace, address)}
    )
  end

  defp maps(class, table), do: Link.new("maps", class.id, table.id, %{"fields" => []})

  # The two modules: `core` has the entity, `web` its repository and the
  # code that uses it; with more elements and links, and without the repository in
  # `core`.
  defp analyze(elements, links, order \\ & &1) do
    input = modules()
    known = Enum.reject(input.elements, &(&1.key =~ ~r/web\.Cleanup|core\.Members/))
    elements = order.(known ++ elements)

    {:ok, c} =
      Analyzer.analyze(%{input | elements: elements, links: order.(input.links ++ links)})

    names = Map.new(elements ++ c.elements, &{&1.id, &1})

    uses =
      for %{type: type} = l <- c.links,
          type in ["reads", "writes"],
          @web <> name <- [names[l.from].key],
          to = names[l.to],
          do: {name |> String.split("(") |> hd(), type, {to.source, to.name}}

    warnings =
      for d <- c.diagnostics, d.code in [:ambiguous_entity, :unresolved_entity], do: d.message

    {Enum.sort(uses), warnings, c}
  end

  defp member(source \\ "core") do
    Enum.find(modules().elements, &(&1.key == @member and &1.source == "core"))
    |> then(
      &if(source == "core", do: &1, else: Element.new("unit", source, @member, name: "Member"))
    )
  end

  test "a repository and the EntityManager use the table of an entity in another JAR" do
    table = table("core", "core", "member")
    {uses, warnings, c} = analyze([table], [maps(member(), table)])
    member = {"core", "member"}

    assert uses == [
             {"MemberRepository#findByName", "reads", member},
             {"MemberRepository#save", "writes", member},
             {"MemberRepository#search", "reads", member},
             # Native SQL names the same table, not one of its own.
             {"MemberRepository#unnamed", "reads", member},
             {"MemberService#join", "writes", member}
           ]

    assert warnings == []
    refute Enum.any?(c.elements, &(&1.type == "dataset" and &1.name == "member"))

    # The order of the elements and links changes nothing.
    assert {^uses, [], _} = analyze([table], [maps(member(), table)], &Enum.reverse/1)
  end

  test "an entity that several other JARs have gives a warning and no table" do
    tables = [table("core", "core", "member"), table("copy", "copy", "member")]
    copy = member("copy")
    links = [maps(member(), hd(tables)), maps(copy, List.last(tables))]
    {uses, warnings, _} = analyze([copy | tables], links)

    refute Enum.any?(uses, fn {_, _, {source, _}} -> source in ["core", "copy"] end)

    assert Enum.any?(
             warnings,
             &(&1 =~ "#{@member}: several artifacts of the map have this entity")
           )
  end

  test "an entity that no JAR has gives a warning" do
    assert {_, [warning], _} = analyze([], [])
    assert warning == "#{@web}MemberRepository: its entity #{@member} maps to no table"
  end

  # `count` classes, each with its table, in a source of its own.
  defp entities(classes) do
    for {source, key, table} <- classes,
        do: {Element.new("unit", source, key), Link.new("maps", key, table)}
  end

  defp find(classes, own),
    do:
      ForeignEntities.find(
        entities(classes),
        MapSet.new(own),
        &List.last(String.split(&1.key, "."))
      )

  test "an entity of the artifact comes first, also by the name that JPQL has" do
    found = find([{"a", "a.Order", "t1"}, {"b", "a.Order", "t2"}, {"b", "b.Order", "t3"}], ["t1"])

    assert found.entities == %{"b.Order" => ["t3"]}
    assert found.sources == %{"b.Order" => "b"}
  end

  test "two entities with one name are only clear by their classes" do
    found = find([{"b", "b.Order", "t2"}, {"c", "c.Order", "t3"}], [])

    assert found.entities == %{
             "b.Order" => ["t2"],
             "c.Order" => ["t3"],
             "Order" => [{:several, {:entity, "Order"}}]
           }
  end

  test "the work grows with the number of entities" do
    count = fn n ->
      maps = entities(for i <- 1..n, do: {"s#{rem(i, 9)}", "p.E#{i}", "t#{i}"})

      SdmapTest.CallCount.total([ForeignEntities, Enum, Map, MapSet], fn ->
        ForeignEntities.find(maps, MapSet.new(), & &1.key)
      end)
    end

    assert count.(1000) < 2.1 * count.(500)
  end
end
