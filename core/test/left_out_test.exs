# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCore.LeftOutTest do
  use ExUnit.Case, async: false

  Code.require_file("../../spec/test/support/call_count.ex", __DIR__)

  alias SdmapCore.{Found, LeftOut}
  alias SdmapSdk.Analyzer.Contribution
  alias SdmapSdk.{Element, Enrichment, Link}

  defp unit(key, opts \\ []), do: Element.new("unit", "app", key, opts)
  defp function(key, parent), do: Element.new("function", "app", key, parent: parent.id)
  defp calls(a, b, attributes \\ %{}), do: Link.new("calls", a.id, b.id, attributes)

  defp contribution(c, existing),
    do: LeftOut.contribution(c, Map.new(existing, &{&1.id, &1}), MapSet.new(["app"]))

  test "of a contribution only what does not fit is left out, with what counts on it" do
    known = unit("a.Known")
    nameless = unit("a.Nameless", name: "")
    inside = function("a.Nameless#b()V", nameless)
    fine = function("a.Known#c()V", known)
    lost = function("a.Lost#d()V", unit("a.Lost"))

    elements = [nameless, inside, fine, lost, known]
    links = [calls(fine, inside), calls(fine, fine), calls(fine, unit("a.Other"))]
    renamed = %{unit("a.One") | key: "a.Two"}
    other = Element.new("unit", "other", "a.Other")

    {c, errors} =
      contribution(%Contribution{elements: elements ++ [renamed, other], links: links}, [known])

    assert c.elements == [fine]
    assert c.links == [calls(fine, fine)]

    assert Enum.map(errors, & &1.message) == [
             "left out (it has no name): the unit a.Nameless with 1 element and 1 link",
             "left out (it exists already): the unit a.Known",
             "left out (its id does not match its type, source and key): the unit a.Two",
             "left out (its source is not configured): the unit a.Other",
             "left out (its parent does not exist): the function a.Lost#d()V",
             "a.Known#c()V: left out (an element that it joins does not exist): " <>
               "its link calls to the unknown element " <>
               String.slice(unit("a.Other").id, 0, 12)
           ]

    assert Enum.map(errors, & &1.location["element"]) == [nil, nil, nil, nil, nil, fine.id]
  end

  test "an enrichment that cannot be applied is left out, the others stay" do
    known = unit("a.Known", attributes: %{"kind" => "class", "graph" => %{"kind" => "node"}})
    add = &Enrichment.new(known.id, attributes: &1)
    good = [add.(%{"role" => "bean", "diagnostics" => []}), add.(%{"diagnostics" => []})]

    bad = [
      {add.(%{"role" => "web"}), "another one sets the same attribute"},
      {add.(%{"kind" => "interface"}), "the element has the attribute already"},
      {add.(%{"steps" => %{}}), "its diagnostics or steps are not a list"},
      {add.(%{"containers" => []}), "its containers are not a map"},
      {add.(%{"graph" => %{"kind" => "edge"}}),
       "its graph is not of the kind that the element has"},
      {Enrichment.new(known.id, layers: ["No Layer"]), "a layer name is invalid"}
    ]

    enrichments = good ++ Enum.map(bad, &elem(&1, 0))
    {c, errors} = contribution(%Contribution{enrichments: enrichments}, [known])
    assert c.enrichments == good

    names = ~w(role kind steps containers graph) ++ ["No Layer"]

    assert Enum.map(errors, & &1.message) ==
             for(
               {{_, reason}, name} <- Enum.zip(bad, names),
               do: "a.Known: left out (#{reason}): what an analyzer added (#{name})"
             )
  end

  # What `invalid/4` makes of a map with an error at each of the `paths`.
  defp invalid(elements, links, paths, given) do
    found = Found.add(%Found{}, elements, %{}, links)

    map = %{
      "elements" => Enum.map(found.elements, &Element.to_json/1),
      "links" => Enum.map(found.links, &Link.to_json/1)
    }

    at = fn list, item -> Enum.find_index(Map.fetch!(found, list), &(&1 == item)) end

    errors =
      for {list, item, rest} <- paths, do: {"/#{list}/#{at.(list, item)}#{rest}", "is wrong"}

    LeftOut.invalid(found, map, errors, given)
  end

  test "what the check of the map finds is left out alone and names who gave it" do
    unit = unit("a.A")
    [b, c, d] = for n <- ~w(b c d), do: function("a.A##{n}()V", unit)
    d = %{d | attributes: %{"steps" => [], "kind" => "method"}}
    c = %{c | attributes: %{"steps" => [], "control_flow" => %{}}}
    [bc, cd, dd] = links = [calls(b, c), calls(c, d), calls(d, d)]
    given = [{"jar", %Contribution{elements: [unit, b, c, d], links: links}}]
    steps = %Contribution{enrichments: [Enrichment.new(d.id, attributes: %{"steps" => []})]}
    given = given ++ [{"spring", steps}]

    {found, errors} =
      invalid(
        [unit, b, c, d],
        links,
        [
          {:links, dd, "/attributes/order"},
          {:links, dd, "/attributes/nodes"},
          {:elements, d, "/attributes/steps/0"},
          {:elements, b, "/name"},
          {:elements, c, "/attributes/control_flow"}
        ],
        given
      )

    assert found.links == [cd]
    assert bc not in found.links
    d = %{d | attributes: %{"kind" => "method"}}
    c = %{c | attributes: %{}}
    assert Enum.sort(found.elements) == Enum.sort([unit, c, d])
    assert found.by_id == Map.new([unit, c, d], &{&1.id, &1})

    assert for(e <- errors, do: {e.location["analyzer"], e.location["element"], e.message}) == [
             {"jar", d.id,
              "a.A#d()V: left out (attributes/order is wrong): its link calls to the function a.A#d()V"},
             {"spring", d.id,
              "a.A#d()V: left out (attributes/steps/0 is wrong): its attribute steps"},
             {"jar", unit.id, "a.A: left out (name is wrong): the function a.A#b()V with 1 link"},
             {"jar", c.id,
              "a.A#c()V: left out (attributes/control_flow is wrong): " <>
                "its attribute control_flow and steps"}
           ]
  end

  test "an error about nothing that an analyzer gave stays one of the build" do
    unit = unit("a.A")
    assert invalid([unit], [], [{:elements, unit, "/attributes/usage"}], []) == :none

    assert LeftOut.invalid(%Found{}, %{"elements" => [], "links" => []}, [{"/name", "x"}], []) ==
             :none
  end

  test "leaving out grows with what was found" do
    count = fn n ->
      units = for i <- 1..n, do: unit("a.U#{i}")
      functions = for u <- units, do: function(u.key <> "#a()V", u)
      links = for f <- functions, do: calls(f, f)
      paths = for u <- units, do: {:elements, u, "/name"}

      SdmapTest.CallCount.total([LeftOut], fn ->
        invalid(units ++ functions, links, Enum.take(paths, 20), [])
      end)
    end

    assert count.(200) < 2.5 * count.(100)
  end
end
