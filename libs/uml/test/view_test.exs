# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapUml.ViewTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  import SdmapUml.TestHelper

  alias SdmapSdk.{Element, Link}
  alias SdmapUml.{Node, View}

  @all ["java", "spring"]

  # A package with a bean class A (method a1, a2) and a plain class B
  # (method b1), and a bean component that represents A.
  defp small do
    artifact = Element.new("artifact", "s", "app", layers: [])
    p = Element.new("namespace", "s", "p", parent: artifact.id, layers: ["java"])
    a = Element.new("unit", "s", "p.A", parent: p.id, layers: ["java", "spring"])
    a1 = Element.new("function", "s", "p.A#a1()V", parent: a.id, layers: ["java"])
    a2 = Element.new("function", "s", "p.A#a2()V", parent: a.id, layers: ["java"])
    b = Element.new("unit", "s", "p.B", parent: p.id, layers: ["java"])
    b1 = Element.new("function", "s", "p.B#b1()V", parent: b.id, layers: ["java"])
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

  test "without abstractions, representing elements are left out" do
    m = small()

    {elements, links} =
      View.project(m.elements, m.links, %{name: "code", layers: @all, abstractions: []})

    refute {"component", "p.A"} in keys(elements)
    assert {"unit", "p.A"} in keys(elements)
    assert length(links) == 4
    refute Enum.any?(links, &(&1.type == "represents"))
  end

  test "a client that a call names stays in a view without shadowing what it represents" do
    m = small()
    %{a1: a1, b1: b1, artifact: artifact} = m.ids

    channel =
      Element.new("component", "s", "grpc channel x", parent: artifact.id, layers: ["spring"])

    op = Element.new("operation", "s", "grpc x Svc/Call", parent: artifact.id, layers: [])

    links =
      m.links ++
        [
          Link.new("represents", channel.id, a1.id),
          Link.new("requests", b1.id, op.id, %{"clients" => [channel.id]}),
          Link.new("intercepts", m.ids.a2.id, channel.id)
        ]

    elements = m.elements ++ [channel, op]
    code = %{name: "code", layers: @all, abstractions: []}
    {shown, shown_links} = View.project(elements, links, code)

    assert {"component", "grpc channel x"} in keys(shown)
    # It does not shadow the method that builds it.
    assert {"function", "p.A#a1()V"} in keys(shown)
    assert Enum.any?(shown_links, &(&1.type == "intercepts" and &1.to == channel.id))

    # Outside the selected layers, it is left out.
    {shown, _} = View.project(elements, links, %{code | layers: ["java"]})
    refute {"component", "grpc channel x"} in keys(shown)
  end

  test "with its abstraction, a bean hides its class and takes over its links" do
    m = small()
    %{bean: bean, b1: b1, b: b} = m.ids

    {elements, links} =
      View.project(m.elements, m.links, %{name: "spring", layers: @all, abstractions: ["spring"]})

    assert keys(elements) == [
             {"artifact", "app"},
             {"component", "p.A"},
             {"function", "p.B#b1()V"},
             {"namespace", "p"},
             {"unit", "p.B"}
           ]

    # b1 → a1 and b1 → a2 merge into one call; a1 → a2 joins the bean to itself.
    assert links ==
             Enum.sort_by(
               [Link.new("calls", b1.id, bean.id), Link.new("references", b.id, bean.id)],
               &Link.sort_key/1
             )
  end

  test "the shadowed elements lead to the element that shows them" do
    m = small()
    %{bean: bean, a: a, a1: a1, a2: a2} = m.ids
    spring = %{name: "spring", layers: @all, abstractions: ["spring"]}

    {elements, links, shadows} = View.project_with_shadows(m.elements, m.links, spring)
    assert {elements, links} == View.project(m.elements, m.links, spring)
    assert shadows == %{a.id => bean.id, a1.id => bean.id, a2.id => bean.id}

    code = %{name: "code", layers: @all, abstractions: []}
    assert elem(View.project_with_shadows(m.elements, m.links, code), 2) == %{}
  end

  test "a method's own representer comes before its class's" do
    m = small()
    %{bean: bean, a1: a1, a2: a2, b1: b1} = m.ids

    service =
      Element.new("component", "s", "grpc p.A", parent: m.ids.artifact.id, layers: ["grpc"])

    links = [Link.new("represents", service.id, a1.id) | m.links]
    view = %{name: "grpc", layers: @all ++ ["grpc"], abstractions: ["spring", "grpc"]}

    {elements, links, shadows} = View.project_with_shadows([service | m.elements], links, view)

    assert shadows[a1.id] == service.id
    assert shadows[a2.id] == bean.id
    assert {"component", "grpc p.A"} in keys(elements)
    assert {"component", "p.A"} in keys(elements)
    assert Link.new("calls", b1.id, service.id) in links
    assert Link.new("calls", b1.id, bean.id) in links
    assert Link.new("calls", service.id, bean.id) in links
  end

  test "of several fragments that represent one file, the first by id shadows it" do
    artifact = Element.new("artifact", "s", "app", layers: [])
    file = Element.new("template", "s", "t/layout.html", parent: artifact.id, layers: ["files"])

    [x, y] =
      for n <- ["a", "b"],
          do:
            Element.new("area", "s", "t/layout.html > " <> n, parent: artifact.id, layers: ["ui"])

    links = [Link.new("represents", x.id, file.id), Link.new("represents", y.id, file.id)]
    view = %{name: "ui", layers: ["files", "ui"], abstractions: ["ui"]}

    for order <- [links, Enum.reverse(links)] do
      {_, _, shadow} = View.project_with_shadows([artifact, file, x, y], order, view)
      assert shadow[file.id] == min(x.id, y.id)
    end
  end

  test "a package whose classes are all hidden is hidden too" do
    m = small()
    other = Element.new("component", "s", "p.B", parent: m.ids.artifact.id, layers: ["spring"])
    links = [Link.new("represents", other.id, m.ids.b.id) | m.links]

    {elements, links} =
      View.project([other | m.elements], links, %{
        name: "spring",
        layers: @all,
        abstractions: ["spring"]
      })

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
      View.project(m.elements, m.links, %{
        name: "spring",
        layers: ["spring"],
        abstractions: ["spring"]
      })

    assert keys(elements) == [{"artifact", "app"}, {"component", "p.A"}]
    assert links == []
  end

  test "a representer outside the selected layers shadows nothing" do
    m = small()

    {elements, _} =
      View.project(m.elements, m.links, %{
        name: "java",
        layers: ["java"],
        abstractions: ["spring"]
      })

    assert {"unit", "p.A"} in keys(elements)
    refute {"component", "p.A"} in keys(elements)
  end

  # small/0 with a gRPC service (layer grpc) that represents the bean.
  defp chain do
    m = small()
    service = Element.new("grpc_service", "s", "A", parent: m.ids.artifact.id, layers: ["grpc"])
    links = [Link.new("represents", service.id, m.ids.bean.id) | m.links]
    %{m | elements: [service | m.elements], links: links, ids: Map.put(m.ids, :service, service)}
  end

  defp project_chain(abstractions) do
    m = chain()
    layers = ["grpc", "java", "spring"]

    {elements, links} =
      View.project(m.elements, m.links, %{name: "v", layers: layers, abstractions: abstractions})

    {m.ids, keys(elements), links}
  end

  describe "a chain of representers" do
    test "the highest selected abstraction wins and takes over the links below it" do
      {ids, keys, links} = project_chain(["grpc", "spring"])

      assert {"grpc_service", "A"} in keys
      refute {"component", "p.A"} in keys
      refute {"unit", "p.A"} in keys

      assert links ==
               Enum.sort_by(
                 [
                   Link.new("calls", ids.b1.id, ids.service.id),
                   Link.new("references", ids.b.id, ids.service.id)
                 ],
                 &Link.sort_key/1
               )
    end

    test "an abstraction that is not selected passes on what it represents" do
      {ids, keys, links} = project_chain(["grpc"])

      assert {"grpc_service", "A"} in keys
      refute {"component", "p.A"} in keys
      refute {"unit", "p.A"} in keys
      assert Link.new("references", ids.b.id, ids.service.id) in links
    end

    test "a lower abstraction shows when the higher one is not selected" do
      {ids, keys, links} = project_chain(["spring"])

      refute {"grpc_service", "A"} in keys
      assert {"component", "p.A"} in keys
      refute {"unit", "p.A"} in keys
      assert Link.new("references", ids.b.id, ids.bean.id) in links
    end

    test "without abstractions, the code shows as it is" do
      {_ids, keys, links} = project_chain([])

      refute {"grpc_service", "A"} in keys
      refute {"component", "p.A"} in keys
      assert {"unit", "p.A"} in keys
      assert length(links) == 4
    end
  end

  property "the projection does not depend on the order of elements and links" do
    m = chain()
    view = %{name: "v", layers: ["grpc" | @all], abstractions: ["grpc", "spring"]}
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

      %{
        view:
          View.project(elements, links, %{
            name: "spring",
            layers: layers,
            abstractions: ["spring"]
          })
      }
    end

    test "frames the beans by stereotype and keeps the plain classes in the code", %{
      view: {elements, links}
    } do
      [app] = SdmapUml.diagrams(elements, links)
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
      [app] = SdmapUml.diagrams(elements, links)
      edges = for e <- app.edges, do: {name(app, e.from), name(app, e.to)}
      assert {"Web", "Services"} in edges
      assert {"Services", "Persistence"} in edges
    end
  end

  test "frames the components of behaviours by stereotype, before the other frames" do
    artifact = Element.new("artifact", "s", "artifact", name: "release")
    ns = Element.new("namespace", "s", "app/X", parent: artifact.id, layers: ["elixir"])

    pairs =
      for {key, stereotypes, behaviours} <- [
            {"X.Analyzer", ["analyzer"], ["X.Behaviour"]},
            {"X.Other", ["analyzer"], ["X.Behaviour"]},
            {"X.Server", ["gen_server"], ["GenServer"]},
            {"X.App", ["application"], ["Application"]},
            {"X.Job", ["component"], nil}
          ] do
        unit = Element.new("unit", "s", key, parent: ns.id, layers: ["elixir"])
        attributes = %{"framework" => "beam", "stereotypes" => stereotypes}

        attributes =
          if behaviours, do: Map.put(attributes, "behaviours", behaviours), else: attributes

        component =
          Element.new("component", "s", key,
            name: key,
            parent: artifact.id,
            layers: ["otp"],
            attributes: attributes
          )

        {[unit, component], Link.new("represents", component.id, unit.id)}
      end

    elements = [artifact, ns | Enum.flat_map(pairs, &elem(&1, 0))]
    links = Enum.map(pairs, &elem(&1, 1))
    view = %{name: "augmented", layers: ["elixir", "otp"], abstractions: ["otp"]}
    {elements, links} = View.project(elements, links, view)
    [app] = SdmapUml.diagrams(elements, links)

    # An application lies in Setup and a component without behaviours in
    # Components, as for Spring.
    frames = for f <- app.children, do: {f.name, Enum.map(f.children, & &1.name)}

    assert frames == [
             {"Analyzers", ["X.Analyzer", "X.Other"]},
             {"Gen servers", ["X.Server"]},
             {"Setup", ["X.App"]},
             {"Components", ["X.Job"]}
           ]
  end

  defp name(app, id), do: Enum.find_value(app.children, &(&1.id == id && &1.name))
end
