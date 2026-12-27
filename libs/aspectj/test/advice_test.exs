# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapAspectJ.AdviceTest do
  use ExUnit.Case, async: true

  alias SdmapAspectJ.{Advice, Pointcut}
  alias SdmapJavaFlow.{Classes, Types}
  alias SdmapSdk.Element

  @aspectj "org.aspectj.lang.annotation."
  @pjp "Lorg/aspectj/lang/ProceedingJoinPoint;"

  defp annotation(type, values \\ %{}), do: %{"type" => @aspectj <> type, "values" => values}

  defp class(name, attributes),
    do: %Element{
      id: name,
      type: "unit",
      key: name,
      name: name,
      source: "app",
      attributes: Map.merge(%{"kind" => "class", "super" => "java.lang.Object"}, attributes)
    }

  defp method(class, signature, annotations, attributes \\ %{}) do
    [name, descriptor] = String.split(signature, "(")

    %Element{
      id: "#{class}##{signature}",
      type: "function",
      key: "#{class}##{signature}",
      name: name,
      source: "app",
      parent: class,
      attributes:
        Map.merge(
          %{
            "kind" => "method",
            "descriptor" => "(" <> descriptor,
            "access" => ["public"],
            "annotations" => annotations
          },
          attributes
        )
    }
  end

  defp find(annotations, type), do: Enum.filter(annotations, &(&1["type"] == type))

  defp read(classes, methods, aspect) do
    java = Classes.index(classes, methods)
    {java, Advice.read(java, [java.types[aspect]], &find/2)}
  end

  test "a class is an aspect by its own annotation or one above it" do
    java =
      Classes.index(
        [
          class("a.Base", %{"annotations" => [annotation("Aspect")]}),
          class("a.Log", %{"super" => "a.Base"}),
          class("a.Shop", %{})
        ],
        []
      )

    assert Enum.map(
             ~w(a.Base a.Log a.Shop),
             &Advice.aspect?(java, java.types[&1], fn a, t ->
               find(a, t)
             end)
           ) == [true, true, false]
  end

  test "an aspect has the advice of its super class, with the pointcut that it gives itself" do
    service = %{"value" => "within(a.shop.*)"}

    {java, {[advice], []}} =
      read(
        [
          class("a.Base", %{"access" => ["abstract"]}),
          class("a.Log", %{"super" => "a.Base", "annotations" => [annotation("Aspect")]}),
          class("a.shop.Shop", %{}),
          class("a.other.Other", %{})
        ],
        [
          method("a.Base", "log()V", [annotation("Before", %{"value" => "service()"})]),
          method("a.Base", "service()V", [annotation("Pointcut", %{"value" => ""})]),
          method("a.Log", "service()V", [annotation("Pointcut", service)]),
          method("a.shop.Shop", "buy()V", []),
          method("a.other.Other", "buy()V", [])
        ],
        "a.Log"
      )

    assert %{phase: "before", expression: "service()", proceeds: nil} = advice
    assert {advice.aspect.key, advice.method.key} == {"a.Log", "a.Base#log()V"}

    types = Types.new(java)
    lookup = &Types.get(types, &1)

    outcomes =
      for class <- ~w(a.shop.Shop a.other.Other) do
        points =
          Advice.join_points(java, Classes.methods(java, java.types[class]), fn _ -> %{} end)

        advice.pointcut
        |> Pointcut.on_class(class, nil, lookup)
        |> Pointcut.match(points["#{class}#buy()V"])
      end

    assert outcomes == [:yes, :no]
  end

  test "advice whose pointcut does not parse comes with the reason" do
    {_, {[], [{advice, reason}]}} =
      read(
        [class("a.Log", %{"annotations" => [annotation("Aspect")]})],
        [method("a.Log", "log()V", [annotation("After", %{"value" => "execution("})])],
        "a.Log"
      )

    assert advice.method.key == "a.Log#log()V"
    assert is_binary(reason)
  end

  test "around advice whose code is not known possibly goes on, other advice is not asked" do
    {java, {advices, []}} =
      read(
        [class("a.Log", %{"annotations" => [annotation("Aspect")]})],
        [
          method("a.Log", "after()V", [annotation("After", %{"value" => "within(a..*)"})]),
          method(
            "a.Log",
            "around(#{@pjp})Ljava/lang/Object;",
            [annotation("Around", %{"value" => "within(a..*)"})]
          )
        ],
        "a.Log"
      )

    {advices, places} = Advice.proceeds(java, Types.new(java), advices)
    assert Enum.map(advices, &{&1.phase, &1.proceeds}) == [{"after", nil}, {"around", "possible"}]
    assert places == %{}
  end

  test "advice declared elsewhere takes the types of its parameters by name" do
    method = method("a.Pojo", "log(Ljava/lang/String;)V", [], %{"parameter_names" => ["text"]})
    java = Classes.index([class("a.Pojo", %{})], [method])

    advice = fn method, names, expression ->
      %{
        aspect: java.types["a.Pojo"],
        method: method,
        phase: "before",
        returning: nil,
        arg_names: names,
        expression: expression,
        file: "a.xml"
      }
    end

    for {method, names, bindings} <- [
          {method, nil, %{"text" => "java.lang.String"}},
          {method, "id", %{"id" => "java.lang.String"}},
          {nil, nil, %{}}
        ] do
      assert {:ok, %{scope: %{bindings: ^bindings}, proceeds: nil, file: "a.xml"} = declared} =
               Advice.declared(java, advice.(method, names, "within(a..*)"), &find/2)

      refute Map.has_key?(declared, :arg_names)
    end

    assert {:error, {%{file: "a.xml"}, reason}} =
             Advice.declared(java, advice.(method, nil, "within("), &find/2)

    assert is_binary(reason)
  end

  test "class files are read only if a pointcut asks for declared exceptions" do
    read = fn class ->
      send(self(), {:read, class.key})
      :error
    end

    for {expression, asked} <- [
          {"execution(* *(..))", false},
          {"execution(* *(..) throws java.io.IOException)", true}
        ] do
      {java, {advices, []}} =
        read(
          [class("a.Log", %{"annotations" => [annotation("Aspect")]})],
          [method("a.Log", "log()V", [annotation("Before", %{"value" => expression})])],
          "a.Log"
        )

      assert Advice.throws(advices, read).(java.types["a.Log"]) == %{}
      if asked, do: assert_received({:read, "a.Log"}), else: refute_received({:read, _})
    end
  end

  test "@AfterReturning takes only what its parameter can hold" do
    values = %{"pointcut" => "within(a..*)", "returning" => "text"}

    {java, {[advice], []}} =
      read(
        [class("a.Log", %{"annotations" => [annotation("Aspect")]})],
        [
          method("a.Log", "log(Ljava/lang/String;)V", [annotation("AfterReturning", values)], %{
            "parameter_names" => ["text"]
          })
        ],
        "a.Log"
      )

    types = Types.new(java)
    returned = &Advice.returned(advice, method("a.Shop", &1, []), fn t -> Types.get(types, t) end)

    assert Enum.map(
             [
               "name()Ljava/lang/String;",
               "any()Ljava/lang/Object;",
               "count()Ljava/lang/Integer;"
             ],
             returned
           ) == [:yes, :maybe, :no]
  end
end
