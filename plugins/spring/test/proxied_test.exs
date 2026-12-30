# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.ProxiedTest do
  use ExUnit.Case, async: true

  alias SdmapSdk.Element
  alias SdmapSpring.{AnnotationCode, Aop, Aspects, Java, Proxied}
  alias SdmapSpringConfig.Values

  @context "org.springframework.context.annotation."
  @component "org.springframework.stereotype.Component"
  @crud "org.springframework.data.repository.CrudRepository"
  @tx "org.springframework.transaction.annotation."

  defp artifact, do: %Element{id: "artifact", type: "artifact", key: "a", name: "a", source: "s"}
  defp annotation(type, values \\ %{}), do: %{"type" => type, "values" => values}

  defp class(name, kind, attributes \\ %{}) do
    %Element{
      id: name,
      type: "unit",
      key: "a." <> name,
      name: name,
      source: "s",
      parent: "artifact",
      attributes:
        Map.merge(
          %{"kind" => kind, "access" => ["public"], "interfaces" => [], "annotations" => []},
          attributes
        )
    }
  end

  defp method(class, name, attributes \\ %{}) do
    %Element{
      id: class <> "#" <> name,
      type: "function",
      key: "a.#{class}##{name}()V",
      name: name <> "()",
      source: "s",
      parent: class,
      attributes:
        Map.merge(
          %{
            "kind" => "method",
            "access" => ["public"],
            "annotations" => [],
            "descriptor" => "()V",
            "parameters" => [],
            "returns" => "void"
          },
          attributes
        )
    }
  end

  defp interface(name, method, attributes \\ %{}),
    do: [class(name, "interface", attributes), abstract(name, method)]

  defp abstract(class, name), do: method(class, name, %{"access" => ["abstract", "public"]})

  defp implementation(name, interface, method),
    do: [class(name, "class", %{"interfaces" => ["a." <> interface]}), method(name, method)]

  # A `@Bean` method of the configuration that returns one of `nodes`.
  defp bean(name, type, nodes) do
    values = for {_, i} <- Enum.with_index(nodes), do: %{"node" => i}
    value = if match?([_], values), do: hd(values), else: %{"one_of" => values}
    flow = %{"nodes" => nodes ++ [%{"kind" => "return", "value" => value}]}

    method("Config", name, %{
      "annotations" => [annotation(@context <> "Bean")],
      "returns" => type,
      "control_flow" => flow
    })
  end

  defp create(class), do: %{"kind" => "create", "class" => class}

  # Beans behind interfaces: one class, one of two, unknown, a lambda, and
  # a class of a library.
  defp interfaces do
    lambda = %{"kind" => "call", "lambda" => true, "method" => "a.Config#lambda$rule$0()V"}

    [
      bean("clock", "a.Clock", [create("a.WallClock")]),
      bean("cache", "a.Cache", [create("a.Disk"), create("a.Memory")]),
      bean("gate", "a.Gate", [%{"kind" => "call", "method" => "b.Gates#open()La/Gate;"}]),
      bean("rule", "a.Rule", [lambda]),
      bean("pool", "java.util.concurrent.Executor", [create("b.Pool")]),
      method("Config", "lambda$rule$0", %{"access" => ["private", "static", "synthetic"]}),
      interface("Clock", "now"),
      implementation("WallClock", "Clock", "now"),
      interface("Cache", "get"),
      implementation("Disk", "Cache", "get"),
      implementation("Memory", "Cache", "get"),
      interface("Gate", "pass"),
      implementation("RedGate", "Gate", "pass"),
      interface("Rule", "check")
    ]
  end

  # A repository with a method of its own, an inherited one and one of a
  # fragment.
  defp repository(access \\ ["public"]) do
    above = [@crud, "a.More"]

    save = %{
      "inherited" => [@crud],
      "access" => nil,
      "descriptor" => "(Ljava/lang/Object;)Ljava/lang/Object;",
      "parameters" => ["java.lang.Object"],
      "returns" => "java.lang.Object"
    }

    [
      class("Orders", "interface", %{
        "access" => access,
        "interfaces" => above,
        "generic_interfaces" => [@crud <> "<a.Order, java.lang.Long>", "a.More"]
      }),
      class("Order", "class"),
      abstract("Orders", "open"),
      %{
        method("Orders", "save", save)
        | key: "a.Orders#save(Ljava/lang/Object;)Ljava/lang/Object;"
      },
      interface("More", "more"),
      implementation("MoreImpl", "More", "more")
    ]
  end

  defp config(annotations) do
    enable = annotation(@context <> "EnableAspectJAutoProxy", %{"proxyTargetClass" => true})
    configuration = annotation(@context <> "Configuration")
    class("Config", "class", %{"annotations" => [configuration, enable | annotations]})
  end

  defp world(elements, annotations \\ []) do
    elements = List.flatten([artifact(), config(annotations) | elements])
    java = Java.of(Java.base(elements), artifact())
    {java, Java.classes(java)}
  end

  # What advice with the pointcut runs round, each with whether it is only
  # possible, and the warnings.
  defp advised(pointcut, elements) do
    aspect =
      class("Watch", "class", %{
        "annotations" => [
          annotation(@component),
          annotation("org.aspectj.lang.annotation.Aspect")
        ]
      })

    before = annotation("org.aspectj.lang.annotation.Before", %{"value" => pointcut})
    advice = method("Watch", "watch", %{"annotations" => [before]})
    {java, classes} = world([aspect, advice | elements])
    found = Proxied.find(java, classes)
    read = fn _ -> :error end
    result = Aop.analyze(java, classes, found, read, [], Values.read([]))

    links = for l <- result.links, do: {l.to, l.attributes["heuristic"] == true}
    {Enum.sort(links), Enum.map(result.diagnostics, &{&1.code, &1.message})}
  end

  defp links(pointcut, elements), do: pointcut |> advised(elements) |> elem(0)

  describe "a bean behind the interface that its @Bean method returns" do
    test "is the class that the method creates" do
      assert links("execution(* a.Clock.*(..))", interfaces()) == [{"WallClock", false}]
      assert links("bean(clock)", interfaces()) == [{"WallClock", false}]
      # Not by the name that its class would have as a component.
      assert links("bean(wallClock)", interfaces()) == []
    end

    test "is possibly each class if there are several, or if the code does not tell" do
      assert links("bean(cache)", interfaces()) == [{"Disk", true}, {"Memory", true}]

      assert links("execution(* a.Cache.get())", interfaces()) == [
               {"Disk", true},
               {"Memory", true}
             ]

      assert links("bean(gate)", interfaces()) == [{"RedGate", true}]
    end

    test "is the code of a lambda, by the interface" do
      lambda = [{"Config#lambda$rule$0", false}]
      assert links("execution(* a.Rule.check())", interfaces()) == lambda
      assert links("bean(rule)", interfaces()) == lambda
      assert links("within(a.Config)", interfaces()) |> Enum.filter(&(&1 in lambda)) == []
    end

    test "is what the getObject() of a FactoryBean creates, by the name of that bean" do
      factory = "org.springframework.beans.factory.FactoryBean"

      made = %{
        "returns" => "a.Clock",
        "control_flow" => %{
          "nodes" => [create("a.WallClock"), %{"kind" => "return", "value" => %{"node" => 0}}]
        }
      }

      elements = [
        class("Clocks", "class", %{
          "interfaces" => [factory],
          "annotations" => [annotation(@component)]
        }),
        %{method("Clocks", "getObject", made) | key: "a.Clocks#getObject()La/Clock;"},
        interface("Clock", "now"),
        implementation("WallClock", "Clock", "now")
      ]

      assert {"WallClock", false} in links("bean(clocks)", elements)
    end

    test "is named in a warning if the map does not hold its class" do
      assert {[], [{:aspect_on_library_bean, message}]} = advised("bean(pool)", interfaces())
      assert message =~ "a.Watch: watch"
      assert message =~ "pool (Pool)"
      # A pointcut that selects by types only asks for no library's bean.
      assert {_, []} = advised("execution(* a..*(..))", interfaces())
    end

    test "of two beans of a class, one is possible by its name, both are sure" do
      two = [
        bean("left", "a.Clock", [create("a.WallClock")]),
        bean("right", "a.Clock", [create("a.WallClock")]),
        interface("Clock", "now"),
        implementation("WallClock", "Clock", "now")
      ]

      assert links("bean(left)", two) == [{"WallClock", true}]
      assert links("bean(left) || bean(right)", two) == [{"WallClock", false}]
      assert links("execution(* a.Clock.*(..))", two) == [{"WallClock", false}]
    end
  end

  describe "a Spring Data repository" do
    @own {"Orders#open", false}
    @save {"Orders#save", false}
    @more {"MoreImpl#more", false}

    test "is advised in its own, inherited and fragments' methods" do
      all = Enum.sort([@own, @save, @more])
      assert links("target(a.Orders)", repository()) == all
      assert links("bean(orders)", repository()) == all
      assert links("execution(* a.Orders.open())", repository()) == [@own]
      assert links("execution(* #{@crud}.save(..))", repository()) == [@save]

      assert links(
               "execution(* org.springframework.data.repository.Repository+.*(..))",
               repository()
             ) ==
               all
    end

    test "is a proxy class in the package of the interface only if that is not public" do
      assert links("within(a.Orders)", repository()) == []
      # The class of the fragment is a bean of its own.
      assert links("within(a..*)", repository()) == [{"MoreImpl", false}]

      assert links("within(a..*)", repository([])) ==
               Enum.sort([@own, @save, {"MoreImpl", false}])

      assert links("within(a.*)", repository([])) == links("within(a..*)", repository([]))
      assert @own in links("within(a.Orders+)", repository())
    end

    test "shares the class of a fragment with another one, possible for one of them" do
      other =
        class("Returns", "interface", %{
          "interfaces" => [@crud, "a.More"],
          "generic_interfaces" => [@crud <> "<a.Order, java.lang.Long>", "a.More"]
        })

      both = [other | repository()]
      assert {"MoreImpl#more", true} in links("bean(orders)", both)
      assert {"MoreImpl#more", false} in links("bean(orders) || bean(returns)", both)
    end

    test "goes by the interface that declares the method for @within" do
      marked = fn name ->
        for e <- List.flatten(repository()) do
          if e.id == name,
            do: put_in(e.attributes["annotations"], [annotation("a.Marked")]),
            else: e
        end
      end

      assert links("@within(a.Marked)", marked.("Orders")) == [@own]
      assert links("@within(a.Marked)", marked.("More")) == [@more]
      assert links("@target(a.Marked)", marked.("Orders")) == []
    end
  end

  describe "an annotation" do
    defp transactional(annotated, elements) do
      tx = annotation(@tx <> "Transactional")

      elements =
        for e <- List.flatten(elements) do
          if e.id == annotated, do: put_in(e.attributes["annotations"], [tx]), else: e
        end

      {java, classes} = world(elements, [annotation(@tx <> "EnableTransactionManagement")])

      proxied = Proxied.find(java, classes)
      code = AnnotationCode.context(java, proxied, fn _ -> :error end)
      %{links: links} = Aspects.analyze(java, classes, proxied, code, Values.read([]))

      for l <- links, l.type == "intercepts", l.attributes["transaction"]["implicit"] != true do
        {l.to, l.attributes["heuristic"] == true}
      end
    end

    test "holds for the class behind an interface, possibly if there are several" do
      assert transactional("WallClock", interfaces()) == [{"WallClock", false}]
      assert transactional("Clock", interfaces()) == [{"WallClock#now", false}]
      assert transactional("Memory", interfaces()) == [{"Memory", true}]
    end

    test "holds for a lambda, by its interface, and for the class of a fragment" do
      assert transactional("Rule#check", interfaces()) == [{"Config#lambda$rule$0", false}]
      assert transactional("MoreImpl", repository()) == [{"MoreImpl", false}]
    end
  end

  test "the order of the elements does not change the beans" do
    elements = List.flatten([interfaces(), repository()])
    {java, classes} = world(elements)
    expected = Proxied.find(java, classes)

    for _ <- 1..5 do
      {java, classes} = world(Enum.shuffle(elements))
      assert Proxied.find(java, classes) == expected
    end
  end
end
