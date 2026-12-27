# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.ValidationTest do
  use ExUnit.Case, async: true

  alias SdmapJavaFlow.Constraints
  alias SdmapSdk.Element
  alias SdmapSpring.{AnnotationCode, Aspects, Java, Proxied, WebAspects}
  alias SdmapSpringConfig.Values

  @string "java.lang.String"
  @valid "jakarta.validation.Valid"
  @validated "org.springframework.validation.annotation.Validated"
  @service "org.springframework.stereotype.Service"

  defp annotation(type, values \\ %{}), do: %{"type" => type, "values" => values}

  defp class(name, attributes \\ %{}) do
    defaults = %{"kind" => "class", "access" => ["public"], "interfaces" => []}

    %Element{
      id: name,
      type: "unit",
      key: name,
      name: name,
      source: "s",
      parent: "artifact",
      attributes: Map.merge(defaults, attributes)
    }
  end

  defp method(class, name, parameters, attributes) do
    defaults = %{
      "kind" => "method",
      "access" => ["public"],
      "parameters" => Enum.map(parameters, &elem(&1, 0)),
      "parameter_annotations" => Enum.map(parameters, &elem(&1, 1)),
      "returns" => @string
    }

    %Element{
      id: "#{class}##{name}",
      type: "function",
      key: "#{class}##{name}()",
      name: name,
      source: "s",
      parent: class,
      attributes: Map.merge(defaults, attributes)
    }
  end

  # A constraint `@name` whose check gives `value`.
  defp constraint(name, value \\ "1") do
    check = name <> "Check"
    returned = [%{"kind" => "return", "value" => %{"constant" => value}}]

    [
      class(name, %{
        "kind" => "annotation",
        "annotations" => [
          annotation("jakarta.validation.Constraint", %{"validatedBy" => [%{"class" => check}]})
        ]
      }),
      class(check),
      method(check, "isValid", [{@string, []}, {"Context", []}], %{
        "control_flow" => %{"nodes" => returned}
      })
    ]
  end

  defp order,
    do:
      class("Order", %{
        "fields" => [
          %{"name" => "s", "type" => @string, "annotations" => [annotation("Sku")]},
          %{"name" => "next", "type" => "Order", "annotations" => [annotation(@valid)]}
        ]
      })

  defp library(artifact, version),
    do: %Element{
      id: "lib:" <> artifact,
      type: "library",
      key: artifact,
      name: artifact,
      source: "s",
      parent: "artifact",
      attributes: %{"group" => "g", "artifact" => artifact, "version" => version}
    }

  defp java(elements, libraries, layout \\ "spring-boot") do
    artifact = %Element{
      id: "artifact",
      type: "artifact",
      key: "a",
      name: "a",
      source: "s",
      attributes: %{"layout" => layout}
    }

    java = Java.index(artifact, List.flatten([artifact, libraries | elements]))
    %{java | constraints: Constraints.index(java)}
  end

  defp calls(links),
    do: for(l <- links, l.from =~ "#", do: {l.from, l.attributes["phase"], how(l.attributes)})

  defp how(attributes) do
    case {attributes["heuristic"], attributes["proceeds"]} do
      {true, nil} -> :possible
      {true, proceeds} -> {:possible, proceeds}
      {nil, proceeds} -> proceeds
    end
  end

  # The links to a method of a class with `@Validated`.
  defp proxied(parameters, attributes, groups \\ []) do
    validated =
      annotation(@validated, %{"value" => for(g <- groups, do: %{"class" => g})})

    java =
      java(
        [
          class("Shop", %{"annotations" => [annotation(@service), validated]}),
          method("Shop", "sell", parameters, attributes),
          for(n <- ~w(Sku Other), do: constraint(n)),
          constraint("Never", "0"),
          order()
        ],
        [library("hibernate-validator", "9.0")]
      )

    classes = Java.classes(java)
    proxied = Proxied.find(java, classes)
    code = AnnotationCode.context(java, proxied, fn _ -> :error end)
    calls(Aspects.analyze(java, classes, proxied, code, Values.read([])).links)
  end

  test "the checks of parameters run before a method, those of its result after it" do
    assert proxied([{@string, [annotation("Sku")]}], %{}) == [{"SkuCheck#isValid", "before", nil}]

    assert proxied([{@string, [annotation("Never")]}], %{}) ==
             [{"NeverCheck#isValid", "before", "never"}]

    assert proxied([], %{"annotations" => [annotation("Never")]}) ==
             [{"NeverCheck#isValid", "after_returning", nil}]

    assert proxied([{@string, [annotation("Never")]}], %{"annotations" => [annotation("Never")]}) ==
             [{"NeverCheck#isValid", "around", nil}]

    assert proxied([{"Order", [annotation(@valid)]}], %{}) ==
             [{"SkuCheck#isValid", "before", :possible}]
  end

  test "groups choose the checks" do
    other = [{@string, [annotation("Other", %{"groups" => [%{"class" => "Create"}]})]}]
    assert proxied(other, %{}) == []
    assert proxied(other, %{}, ["Create"]) == [{"OtherCheck#isValid", "before", nil}]
  end

  # The links to a handler method.
  defp handled(parameters, attributes, options \\ []) do
    handler = method("Web", "post", parameters, attributes)

    libraries =
      options[:libraries] ||
        [library("spring-core", "7.0"), library("hibernate-validator", "9.0")]

    java =
      java(
        [
          class("Web", %{"annotations" => options[:annotations] || []}),
          handler,
          constraint("Sku", options[:value] || "1"),
          order()
        ],
        libraries,
        options[:layout] || "spring-boot"
      )

    served = %{
      operation: %{handler | id: "operation", type: "operation"},
      path: "/",
      dispatcher: "",
      handlers: [handler],
      mvc?: true
    }

    found = WebAspects.analyze(java, Java.classes(java), fn _ -> :error end, [served], [])

    for l <- found.links,
        do: assert(%{"mechanism" => "pipeline", "stage" => "handling"} = l.attributes)

    calls(found.links) ++ for d <- found.diagnostics, do: {d.code, d.location["element"]}
  end

  test "an object that a handler method takes is checked before it" do
    for type <- [@valid, @validated, "com.shop.ValidOrder"] do
      assert handled([{"Order", [annotation(type)]}], %{}) == [
               {"SkuCheck#isValid", "before", nil}
             ]
    end

    assert handled([{"Order", []}], %{}) == []
  end

  test "a check that lets nothing pass keeps the handler from running, unless it takes the errors" do
    order = {"Order", [annotation(@valid)]}
    errors = {"org.springframework.validation.BindingResult", []}

    assert handled([order], %{}, value: "0") == [{"SkuCheck#isValid", "before", "never"}]
    assert handled([order, errors], %{}, value: "0") == [{"SkuCheck#isValid", "before", nil}]
  end

  test "a handler's own constraints count with the Spring version, not behind a proxy" do
    sku = [{@string, [annotation("Sku")]}]
    result = %{"annotations" => [annotation("Sku")]}
    hibernate = library("hibernate-validator", "8.0")

    assert handled(sku, %{}) == [{"SkuCheck#isValid", "before", nil}]
    assert handled([], result) == [{"SkuCheck#isValid", "after_returning", nil}]
    assert handled(sku, result) == [{"SkuCheck#isValid", "around", nil}]

    assert handled(sku, %{}, libraries: [library("spring-core", "6.2"), hibernate]) ==
             [{"SkuCheck#isValid", "before", :possible}]

    assert handled(sku, %{}, libraries: [library("spring-core", "5.3"), hibernate]) == []
    assert handled(sku, %{}, annotations: [annotation(@validated)]) == []
  end

  test "without a validator nothing is checked; where one may be, it is possible" do
    order = [{"Order", [annotation(@valid)]}]
    spring = [library("spring-core", "7.0")]
    possible = [{"SkuCheck#isValid", "before", :possible}]

    assert handled(order, %{}, libraries: spring) == [{:aspect_not_enabled, "Web"}]
    assert handled([], %{}, libraries: spring) == []
    assert handled(order, %{}, libraries: spring, layout: "war") == possible
    assert handled(order, %{}, libraries: []) == possible
  end
end
