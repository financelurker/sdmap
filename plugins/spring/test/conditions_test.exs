# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaFlow.ConditionsTest do
  use ExUnit.Case, async: true

  import SdmapSpring.TestHelper

  alias SdmapJavaFlow.{Conditions, Injection}
  alias SdmapSdk.Element
  alias SdmapSpring.{Analyzer, Events, Java, Proxied}

  @context "org.springframework.context.annotation."
  @property "org.springframework.boot.autoconfigure.condition.ConditionalOnProperty"
  @component "org.springframework.stereotype.Component"

  defp annotation(type, values \\ %{}), do: %{"type" => type, "values" => values}
  defp profile(name \\ "test"), do: annotation(@context <> "Profile", %{"value" => [name]})

  defp class(name, annotations, attributes \\ %{}) do
    defaults = %{"kind" => "class", "access" => ["public"], "interfaces" => []}
    attributes = defaults |> Map.merge(attributes) |> Map.put("annotations", annotations)
    Element.new("unit", "app", "a." <> name, attributes: attributes)
  end

  defp method(owner, name, annotations, attributes) do
    attributes =
      Map.merge(
        %{"kind" => "method", "access" => ["public"], "annotations" => annotations},
        attributes
      )

    Element.new("function", "app", "#{owner.key}##{name}",
      parent: owner.id,
      attributes: attributes
    )
  end

  defp java(elements) do
    artifact = Element.new("artifact", "app", "app")
    Java.of(Java.base([artifact | elements]), artifact)
  end

  # The app with annotations added to the classes whose key ends with one
  # of `names`.
  defp annotated(elements, names, added \\ [profile()]) do
    for e <- elements do
      if e.type == "unit" and String.ends_with?(e.key, names),
        do: %{e | attributes: Map.update(e.attributes, "annotations", added, &(&1 ++ added))},
        else: e
    end
  end

  # Of the links of a type from the classes whose key ends with one of
  # `names`: whether they are heuristic.
  defp heuristic({:ok, c}, elements, type, names) do
    keys = Map.new(elements, &{&1.id, &1.key |> String.split("#") |> hd()})

    for l <- c.links,
        l.type == type,
        String.ends_with?(keys[l.from] || "", names),
        uniq: true,
        do: l.attributes["heuristic"] == true
  end

  test "a condition counts by its own name and through an annotation of the application" do
    java =
      java([
        class("Dev", [profile(), annotation("a.Loop")], %{"kind" => "annotation"}),
        class("Loop", [annotation("a.Dev")], %{"kind" => "annotation"})
      ])

    property = annotation(@property, %{"name" => ["x"]})
    own = annotation(@context <> "Conditional")

    for {annotations, conditions} <- [
          {[annotation(@component)], []},
          {[annotation("b.ConditionalOnMoon")], []},
          {[annotation(@component), profile()], [profile()]},
          {[property, own, own], [property, own]},
          {[annotation("a.Dev")], [profile()]}
        ] do
      assert Conditions.of(java, class("X", annotations)) == Enum.sort(conditions)
    end
  end

  describe "a bean with a condition" do
    @point %{"name" => "mail", "annotations" => []}

    defp chosen(beans, point \\ @point),
      do: beans |> Injection.choose(point) |> Enum.flat_map(& &1.names)

    test "arrives beside the one that arrives without it" do
      plain = %{names: ["plain"]}
      primary = %{names: ["primary"], primary: true, conditions: [profile()]}
      named = %{names: ["mail"], conditions: [profile("cloud")]}

      assert chosen([plain, primary]) == ["primary", "plain"]
      assert chosen([plain, named]) == ["mail", "plain"]
      assert chosen([plain, primary, named]) == ["primary", "mail", "plain"]
    end

    test "arrives alone if no other can take its place" do
      primary = %{names: ["primary"], primary: true, conditions: [profile()]}
      same = %{names: ["same"], conditions: [profile(), profile("cloud")]}
      qualifier = "org.springframework.beans.factory.annotation.Qualifier"
      asked = %{@point | "annotations" => [annotation(qualifier, %{"value" => "primary"})]}

      assert chosen([primary]) == ["primary"]
      assert chosen([primary, same]) == ["primary"]
      assert chosen([%{names: ["plain"]}, primary], asked) == ["primary"]
    end

    test "changes nothing where a bean without a condition arrives" do
      plain = %{names: ["mail"]}
      assert chosen([plain, %{names: ["other"], conditions: [profile()]}]) == ["mail"]
    end
  end

  test "a class is conditional if everything that makes it a bean is" do
    configuration = annotation(@context <> "Configuration")
    import = &annotation(@context <> "Import", %{"value" => [%{"class" => "a." <> &1}]})
    bean = annotation(@context <> "Bean")
    returns = &%{"returns" => "a." <> &1}
    on = class("On", [configuration, import.("Both")])
    off = class("Off", [configuration, profile(), import.("Imported"), import.("Both")])

    elements = [
      on,
      off,
      class("Component", [annotation(@component), profile()]),
      class("Free", [annotation(@component)]),
      class("Imported", []),
      class("Both", []),
      class("Made", []),
      class("Asked", []),
      class("Twice", []),
      method(off, "made()", [bean], returns.("Made")),
      method(on, "asked()", [bean, profile()], returns.("Asked")),
      method(on, "twice()", [bean], returns.("Twice")),
      method(off, "twice()", [bean], returns.("Twice"))
    ]

    java = java(elements)

    assert Proxied.find(java, Java.classes(java)).conditional ==
             MapSet.new(~w(a.Asked a.Component a.Imported a.Made a.Off))
  end

  test "the advice of a conditional aspect is possible" do
    elements = aop_app_elements()
    names = ["LoggingAspect"]
    before = heuristic(Analyzer.analyze(aop_app(elements)), elements, "intercepts", names)
    assert false in before

    changed = annotated(elements, names)
    assert heuristic(Analyzer.analyze(aop_app(changed)), changed, "intercepts", names) == [true]
  end

  test "so is that of advisors from a conditional configuration" do
    elements = advisors_app_elements()
    config = ["AdvisorConfig"]
    analyze = &Analyzer.analyze(%{advisors_app() | elements: &1})
    assert false in heuristic(analyze.(elements), elements, "intercepts", config)

    changed = annotated(elements, config)
    assert heuristic(analyze.(changed), changed, "intercepts", config) == [true]
  end

  test "so are filters, interceptors and controller advice with a condition" do
    elements = web_aspects_app_elements()
    names = ~w(AuditFilter RequestLogFilter AdminInterceptor TimingInterceptor GlobalErrors)
    analyze = &Analyzer.analyze(web_aspects_app(&1))

    for name <- names,
        do: assert(false in heuristic(analyze.(elements), elements, "intercepts", [name]))

    beans = for %{type: "unit", key: key} <- elements, do: key
    changed = annotated(elements, beans)

    for name <- names,
        do: assert(heuristic(analyze.(changed), changed, "intercepts", [name]) == [true], name)
  end

  test "so is a listener of a conditional bean" do
    listener = annotation("org.springframework.context.event.EventListener")
    lines = %{"parameters" => ["a.Placed"], "descriptor" => "(La/Placed;)V"}
    lis = class("Lis", [annotation(@component), profile()])
    java = java([lis, method(lis, "on(La/Placed;)V", [listener], lines), class("Placed", [])])

    assert [%{heuristic: false}] = Events.listeners(java, Java.classes(java))

    java = %{java | conditional: MapSet.new(["a.Lis"])}
    assert [%{heuristic: true}] = Events.listeners(java, Java.classes(java))
  end
end
