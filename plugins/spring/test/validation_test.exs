# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.ValidationTest do
  use ExUnit.Case, async: true

  alias SdmapJavaFlow.Constraints
  alias SdmapSdk.Element
  alias SdmapSpring.{AnnotationCode, Aspects, Java, Proxied, ValidatedObjects, WebAspects}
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

    java = Java.of(Java.base(List.flatten([artifact, libraries | elements])), artifact)
    %{java | constraints: Constraints.index(java, SdmapJavaFlow.Types.new(java))}
  end

  # The code that checks, and the validation of objects by its name, with what
  # they intercept if that is the validation of an object.
  defp calls(java, %{links: links, objects: objects}) do
    {elements, links} = ValidatedObjects.complete(java, links, objects)

    names =
      for %{attributes: %{"aspect" => %{"of" => _}}} = e <- elements,
          into: %{},
          do: {e.id, e.name}

    for l <- links, from = names[l.from] || (l.from =~ "#" && l.from) do
      call = {from, l.attributes["phase"], how(l.attributes)}
      if names[l.to], do: {names[l.to], call}, else: call
    end
  end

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
    calls(java, Aspects.analyze(java, classes, proxied, code, Values.read([])))
  end

  @sku {"Validation of Order", {"SkuCheck#isValid", "before", nil}}

  test "the checks of parameters run before a method, those of its result after it" do
    assert proxied([{@string, [annotation("Sku")]}], %{}) == [{"SkuCheck#isValid", "before", nil}]

    assert proxied([{@string, [annotation("Never")]}], %{}) ==
             [{"NeverCheck#isValid", "before", "never"}]

    assert proxied([], %{"annotations" => [annotation("Never")]}) ==
             [{"NeverCheck#isValid", "after_returning", nil}]

    assert proxied([{@string, [annotation("Never")]}], %{"annotations" => [annotation("Never")]}) ==
             [{"NeverCheck#isValid", "around", nil}]

    assert proxied([{"Order", [annotation(@valid)]}], %{}) ==
             [{"Validation of Order", "before", :possible}, @sku]
  end

  test "groups choose the checks" do
    other = [{@string, [annotation("Other", %{"groups" => [%{"class" => "Create"}]})]}]
    assert proxied(other, %{}) == []
    assert proxied(other, %{}, ["Create"]) == [{"OtherCheck#isValid", "before", nil}]
  end

  test "the validation of an object is for its groups, and there only if a check counts" do
    order = [{"Order", [annotation(@valid)]}]
    assert proxied(order, %{}, ["Create"]) == []

    java = java([constraint("Sku"), order(), class("Cart", cart())], [])
    objects = [{:object, "Cart", ["Create"]}, {:object, "Order", ["Create"]}]
    {elements, links} = ValidatedObjects.complete(java, [], objects)
    keys = Map.new(elements, &{&1.id, &1.key})

    assert for(%{attributes: %{"aspect" => %{"of" => of}}} = e <- elements, do: {e.name, of}) ==
             [{"Validation of Cart (Create)", "Cart (Create)"}]

    assert Enum.map(links, &{&1.from, keys[&1.to]}) ==
             [{"SkuCheck#isValid", "aspect spring validation Cart (Create)"}]
  end

  defp cart do
    create = annotation("Sku", %{"groups" => [%{"class" => "Create"}]})

    %{
      "fields" => [
        %{"name" => "s", "type" => @string, "annotations" => [create]},
        %{"name" => "order", "type" => "Order", "annotations" => [annotation(@valid)]}
      ]
    }
  end

  # The links to a handler method.
  defp handled(parameters, attributes, options \\ []) do
    {java, found} = web(parameters, attributes, options)
    calls(java, found) ++ for d <- found.diagnostics, do: {d.code, d.location["element"]}
  end

  # The orders of the links to a handler method, by the name of what runs.
  defp ordered(parameters, options) do
    {java, found} = web(parameters, %{}, options)

    for l <- found.links, into: %{} do
      {if(e = java.by_id[l.from], do: e.name, else: "Validation of Order"), l.attributes["order"]}
    end
  end

  defp web(parameters, attributes, options) do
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
          order() | options[:code] || []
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

    found = WebAspects.analyze(java, Java.classes(java), [], fn _ -> :error end, [served], [])

    for l <- found.links,
        do: assert(%{"mechanism" => "pipeline", "stage" => "handling"} = l.attributes)

    {java, found}
  end

  test "an object that a handler method takes is checked before it" do
    for type <- [@valid, @validated, "com.shop.ValidOrder"] do
      assert handled([{"Order", [annotation(type)]}], %{}) == [
               {"Validation of Order", "before", nil},
               @sku
             ]
    end

    assert handled([{"Order", []}], %{}) == []
  end

  test "a check that lets nothing pass keeps the handler from running, unless it takes the errors" do
    order = {"Order", [annotation(@valid)]}
    errors = {"org.springframework.validation.BindingResult", []}

    assert handled([order], %{}, value: "0") ==
             [{"Validation of Order", "before", "never"}, @sku]

    assert handled([order, errors], %{}, value: "0") ==
             [{"Validation of Order", "before", nil}, @sku]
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

  test "objects are checked with their argument, and all at once where a value has a constraint" do
    order = {"Order", [annotation(@valid)]}
    sku = {@string, [annotation("Sku")]}
    size = {@string, [annotation("jakarta.validation.constraints.Size")]}
    binder = [annotation("org.springframework.web.bind.annotation.InitBinder")]

    ran = fn parameters, version ->
      ordered(parameters,
        libraries: [library("spring-core", version), library("hibernate-validator", "8.0")],
        code: [method("Web", "binder", [], %{"annotations" => binder})],
        annotations: [annotation("org.springframework.web.bind.annotation.RestController")]
      )
    end

    # A binder comes before the check of its object.
    assert ran.([order], "7.0") == %{"binder" => 1, "Validation of Order" => 2}
    assert ran.([order, {@string, []}], "7.0") == %{"binder" => 1, "Validation of Order" => 2}

    assert ran.([sku, order], "7.0") ==
             %{"binder" => 1, "isValid" => 2, "Validation of Order" => 2}

    # Before 6.1, each object with its argument; with 6, either.
    assert ran.([order, size], "5.3") == %{"binder" => 1, "Validation of Order" => 2}

    assert ran.([order, sku], "6.2") ==
             %{"binder" => 1, "isValid" => 2, "Validation of Order" => 2}
  end

  test "without a validator nothing is checked; where one may be, it is possible" do
    order = [{"Order", [annotation(@valid)]}]
    spring = [library("spring-core", "7.0")]
    possible = [{"Validation of Order", "before", :possible}, @sku]

    assert handled(order, %{}, libraries: spring) == [{:aspect_not_enabled, "Web"}]
    assert handled([], %{}, libraries: spring) == []
    assert handled(order, %{}, libraries: spring, layout: "war") == possible
    assert handled(order, %{}, libraries: []) == possible
  end
end
