# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmUml.ViewTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  import SdmUml.TestHelper

  alias SdmSdk.{Element, Link}
  alias SdmUml.{Node, View}

  @all ["java", "spring"]

  # A package with a bean class A (method a1, a2) and a plain class B
  # (method b1), and a bean component that represents A.
  defp small do
    artifact = Element.new("artifact", "s", "app", layers: [])
    p = Element.new("package", "s", "p", parent: artifact.id, layers: ["java"])
    a = Element.new("class", "s", "p.A", parent: p.id, layers: ["java", "spring"])
    a1 = Element.new("method", "s", "p.A#a1()V", parent: a.id, layers: ["java"])
    a2 = Element.new("method", "s", "p.A#a2()V", parent: a.id, layers: ["java"])
    b = Element.new("class", "s", "p.B", parent: p.id, layers: ["java"])
    b1 = Element.new("method", "s", "p.B#b1()V", parent: b.id, layers: ["java"])
    bean = Element.new("component", "s", "p.A", parent: artifact.id, layers: ["spring"])

    links = [
      Link.new("represents", bean.id, a.id),
      Link.new("calls", b1.id, a1.id),
      Link.new("calls", b1.id, a2.id),
      Link.new("calls", a1.id, a2.id),
      Link.new("references", b.id, a.id)
    ]

    %{
      elements: [artifact, p, a, a1, a2, b, b1, bean],
      links: links,
      ids: %{artifact: artifact, p: p, a: a, a1: a1, a2: a2, b: b, b1: b1, bean: bean}
    }
  end

  defp keys(elements), do: elements |> Enum.map(&{&1.type, &1.key}) |> Enum.sort()

  test "without shadowing, representing elements are left out" do
    m = small()

    {elements, links} =
      View.project(m.elements, m.links, %{name: "code", layers: @all, shadow: false})

    refute {"component", "p.A"} in keys(elements)
    assert {"class", "p.A"} in keys(elements)
    assert length(links) == 4
    refute Enum.any?(links, &(&1.type == "represents"))
  end

  test "with shadowing, a bean hides its class and takes over its links" do
    m = small()
    %{bean: bean, b1: b1, b: b} = m.ids

    {elements, links} =
      View.project(m.elements, m.links, %{name: "spring", layers: @all, shadow: true})

    assert keys(elements) == [
             {"artifact", "app"},
             {"class", "p.B"},
             {"component", "p.A"},
             {"method", "p.B#b1()V"},
             {"package", "p"}
           ]

    # b1 → a1 and b1 → a2 merge into one call; a1 → a2 joins the bean to itself.
    assert links ==
             Enum.sort_by(
               [Link.new("calls", b1.id, bean.id), Link.new("references", b.id, bean.id)],
               &Link.sort_key/1
             )
  end

  test "a package whose classes are all hidden is hidden too" do
    m = small()
    other = Element.new("component", "s", "p.B", parent: m.ids.artifact.id, layers: ["spring"])
    links = [Link.new("represents", other.id, m.ids.b.id) | m.links]

    {elements, links} =
      View.project([other | m.elements], links, %{name: "spring", layers: @all, shadow: true})

    assert keys(elements) == [{"artifact", "app"}, {"component", "p.A"}, {"component", "p.B"}]

    assert links ==
             [
               Link.new("calls", other.id, m.ids.bean.id),
               Link.new("references", other.id, m.ids.bean.id)
             ]
             |> Enum.sort_by(&Link.sort_key/1)
  end

  test "elements outside the selected layers stay only as containers" do
    m = small()

    {elements, links} =
      View.project(m.elements, m.links, %{name: "spring", layers: ["spring"], shadow: true})

    assert keys(elements) == [{"artifact", "app"}, {"component", "p.A"}]
    assert links == []
  end

  test "a representer outside the view shadows nothing" do
    m = small()

    {elements, _} =
      View.project(m.elements, m.links, %{name: "java", layers: ["java"], shadow: true})

    assert {"class", "p.A"} in keys(elements)
    refute {"component", "p.A"} in keys(elements)
  end

  property "the projection does not depend on the order of elements and links" do
    m = small()
    view = %{name: "spring", layers: @all, shadow: true}
    expected = View.project(m.elements, m.links, view)

    check all(
            elements <- StreamData.constant(m.elements) |> StreamData.map(&Enum.shuffle/1),
            links <- StreamData.constant(m.links) |> StreamData.map(&Enum.shuffle/1)
          ) do
      assert View.project(elements, links, view) == expected
    end
  end

  describe "the sample app in the view spring" do
    setup do
      {elements, links} = sample_app(:raw)
      layers = elements |> Enum.flat_map(& &1.layers) |> Enum.uniq() |> Enum.sort()
      %{view: View.project(elements, links, %{name: "spring", layers: layers, shadow: true})}
    end

    test "frames the beans by stereotype and keeps the plain classes in the code", %{
      view: {elements, links}
    } do
      [app] = SdmUml.diagrams(elements, links)
      names = Enum.map(app.children, & &1.name)

      assert ["HTTP API", "Web", "Services", "Persistence", "Setup", "Components", "Code" | _] =
               names

      frame = fn name -> Enum.find(app.children, &(&1.name == name)) end
      assert Enum.map(frame.("Web").children, & &1.name) == ["OwnerApi", "OwnerController"]
      assert [%Node{name: "OwnerService", stereotypes: ["service"]}] = frame.("Services").children
      assert Enum.map(frame.("Components").children, & &1.name) == ["CleanupJob"]

      code_classes =
        for p <- frame.("Code").children, c <- p.children, do: c.name

      refute "OwnerService" in code_classes
      assert "Owner" in code_classes
    end

    test "draws the links of hidden classes between the frames of their beans", %{
      view: {elements, links}
    } do
      [app] = SdmUml.diagrams(elements, links)
      edges = for e <- app.edges, do: {name(app, e.from), name(app, e.to)}
      assert {"Web", "Services"} in edges
      assert {"Services", "Persistence"} in edges
    end
  end

  defp name(app, id), do: Enum.find_value(app.children, &(&1.id == id && &1.name))
end
