# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapAspectJ.LoadTimeTest do
  use ExUnit.Case, async: true

  alias SdmapAspectJ.LoadTime
  alias SdmapSdk.Element

  doctest LoadTime

  @annotations "org.aspectj.lang.annotation."

  defp class(name, attributes) do
    attributes = Map.merge(%{"kind" => "class", "super" => "java.lang.Object"}, attributes)
    Element.new("unit", "app", name, attributes: attributes)
  end

  defp method(class, name, access, annotations \\ []) do
    Element.new("function", "app", "#{class}##{name}()V",
      parent: SdmapSpec.Id.element_id("unit", "app", class),
      attributes: %{"descriptor" => "()V", "access" => access, "annotations" => annotations}
    )
  end

  defp annotation(type, value \\ nil),
    do: %{
      "type" => @annotations <> type,
      "values" => if(value, do: %{"value" => value}, else: %{})
    }

  # An aspect with one advice that runs before what the pointcut selects.
  defp aspect(name, pointcut, value \\ nil) do
    [
      class(name, %{"annotations" => [annotation("Aspect", value)]}),
      method(name, "advice", ["public"], [annotation("Before", pointcut)])
    ]
  end

  @methods [{"open", ["public"]}, {"own", ["private"]}, {"make", ["static"]}] ++
             [{"none", ["abstract"]}, {"outside", ["native"]}, {"added", ["synthetic"]}] ++
             [{"<init>", ["public"]}, {"<clinit>", ["static"]}]

  defp shop(name, attributes \\ %{}),
    do: [class(name, attributes) | for({m, access} <- @methods, do: method(name, m, access))]

  defp xml(weaver, aspects),
    do: "<aspectj><weaver>#{weaver}</weaver><aspects>#{aspects}</aspects></aspectj>"

  defp select(files, elements, places \\ fn _ -> [] end) do
    [files]
    |> List.flatten()
    |> Enum.map(&{"META-INF/aop.xml", &1})
    |> LoadTime.read()
    |> LoadTime.select(List.flatten(elements), fn _ -> :none end, places)
  end

  # The selected methods, sorted, `?` behind those that are only possible.
  defp selected(result) do
    selected =
      for %{methods: methods} <- result.selected, {m, sure?} <- methods do
        [class, signature] = String.split(m.key, "#")
        "#{class}.#{String.replace(signature, "()V", "")}#{if(sure?, do: "", else: "?")}"
      end

    Enum.sort(selected)
  end

  test "all methods with code count, not only those that a proxy reaches" do
    files = xml("", ~s(<aspect name="a.Log"/>))
    log = &aspect("a.Log", &1)

    assert selected(select(files, [log.("execution(* a.Shop.*(..))"), shop("a.Shop")])) ==
             ~w(a.Shop.make a.Shop.open a.Shop.own)

    assert selected(select(files, [log.("execution(a.Shop.new(..))"), shop("a.Shop")])) ==
             ["a.Shop.<init>"]

    assert selected(select(files, [log.("within(a.Shop)"), shop("a.Shop")])) ==
             ~w(a.Shop.<init> a.Shop.make a.Shop.open a.Shop.own)
  end

  test "the weaver's include and exclude, and an aspect's scope, limit the classes" do
    classes = [
      shop("a.Shop"),
      shop("a.Bill"),
      shop("b.Shop"),
      aspect("x.Log", "execution(* open())")
    ]

    aspect = ~s(<aspect name="x.Log"/>)

    assert selected(select(xml(~s(<include within="a..*"/>), aspect), classes)) ==
             ~w(a.Bill.open a.Shop.open)

    assert selected(select(xml(~s(<include within="a..* AND !a.Bill"/>), aspect), classes)) == [
             "a.Shop.open"
           ]

    assert selected(select(xml(~s(<exclude within="a..*"/>), aspect), classes)) == ["b.Shop.open"]

    assert selected(select(xml("", ~s(<aspect name="x.Log" scope="b..*"/>)), classes)) ==
             ["b.Shop.open"]

    # A pattern that cannot be read may stand for any class.
    assert selected(select(xml(~s(<include within="a.("/>), aspect), classes)) ==
             ~w(a.Bill.open? a.Shop.open? b.Shop.open?)
  end

  test "the files count together, and choose the aspects" do
    classes = [
      aspect("x.A", "execution(* open())"),
      aspect("x.B", "execution(* own())"),
      shop("a.Shop")
    ]

    files = [
      xml("", ~s(<aspect name="x.A"/>)),
      xml("", ~s(<aspect name="x.B"/><aspect name="x.A"/>))
    ]

    assert selected(select(files, classes)) == ~w(a.Shop.open a.Shop.own)

    excluded = xml("", ~s(<aspect name="x.B"/><aspect name="x.A"/><exclude within="x.A"/>))
    assert selected(select(excluded, classes)) == ["a.Shop.own"]
    assert select(xml("", ~s(<aspect name="lib.C"/>)), classes).unknown == ["lib.C"]
  end

  test "a concrete aspect gives the pointcut that an abstract one leaves open" do
    base = [
      class("x.Base", %{"annotations" => [annotation("Aspect")]}),
      method("x.Base", "where", ["abstract"], [annotation("Pointcut")]),
      method("x.Base", "advice", ["public"], [annotation("Before", "where()")])
    ]

    files =
      xml("", """
      <concrete-aspect name="x.Made" extends="x.Base">
        <pointcut name="where" expression="within(a.Shop) AND execution(* open())"/>
      </concrete-aspect>
      """)

    result = select(files, [base, shop("a.Shop")])
    assert selected(result) == ["a.Shop.open"]
    assert [%{advice: %{method: %{key: "x.Base#advice()V"}}}] = result.selected
  end

  test "what only the run decides is possible" do
    files = xml("", ~s(<aspect name="x.Log"/>))
    shop = shop("a.Shop")
    below = class("a.Sub", %{"super" => "a.Shop", "interfaces" => ["a.Marked"]})
    marked = class("a.Marked", %{"kind" => "interface"})
    run = &selected(select(files, [aspect("x.Log", &1), shop, below, marked]))

    assert run.("execution(* open()) && cflow(execution(* own()))") == ["a.Shop.open?"]
    assert run.("execution(* open()) && if()") == ["a.Shop.open?"]
    assert run.("execution(* open()) && this(a.Marked)") == ["a.Shop.open?"]
    assert run.("execution(* a.Shop.*()) && this(a.Shop)") == ~w(a.Shop.open a.Shop.own)
    assert run.("execution(* a.Shop.*()) && target(java.lang.String)") == []
    assert run.("call(* open())") == []
    assert run.("execution(* open()) || get(* *)") == ["a.Shop.open"]

    each = aspect("x.Log", "execution(* open())", "perthis(execution(* open()))")
    assert selected(select(files, [each, shop])) == ["a.Shop.open?"]
  end

  defp call(at, owner, name, descriptor, static \\ false),
    do: %{at: at, kind: :call, ref: {owner, name, descriptor}, static: static}

  defp access(at, kind, owner, name, type),
    do: %{at: at, kind: kind, ref: {owner, name, type}, static: false}

  # What `open` of `a.Shop` does; `a.Shop` inherits `total` of `a.Base`.
  defp places(%{key: "a.Shop#open()V"}) do
    [
      call(1, "java.util.UUID", "randomUUID", "()Ljava/util/UUID;", true),
      call(2, "a.Store", "open", "()V"),
      call(3, "a.Store", "<init>", "(I)V"),
      access(4, :get, "a.Shop", "total", "I"),
      access(5, :set, "a.Shop", "total", "I"),
      %{at: 6, kind: :handler, ref: "java.io.IOException", static: false}
    ]
  end

  defp places(_method), do: []

  defp shops do
    total = %{"name" => "total", "type" => "int", "access" => ["protected"]}

    [
      class("a.Base", %{"fields" => [total]}),
      shop("a.Shop", %{"super" => "a.Base"}),
      shop("a.Store")
    ]
  end

  defp steps(result) do
    for %{steps: steps} <- result.selected, {%{key: "a.Shop#open()V"}, step, sure?} <- steps do
      if sure?, do: step.at, else: {step.at, :possible}
    end
  end

  defp at_open(advice) do
    steps(select(xml("", ~s(<aspect name="x.Log"/>)), [advice | shops()], &places/1))
  end

  defp before(pointcut), do: at_open(aspect("x.Log", pointcut))

  test "calls, new objects, fields and handlers within methods" do
    assert before("call(* java.util.UUID.randomUUID())") == [1]
    assert before("call(* a.Store.*(..))") == [2]
    assert before("call(private * a.Store.*(..))") == []
    assert before("call(a.Store.new(..))") == [3]
    assert before("get(int a.Shop.total)") == [4]
    assert before("get(protected int a.Base.*)") == [4]
    assert before("get(long *)") == []
    assert before("set(* total)") == [5]
    assert before("handler(java.io.IOException)") == [6]
    assert before("handler(a.Shop)") == []
    assert before("execution(* *(..))") == []
  end

  test "the code round a place, and what it hands on, limit it" do
    calls = "call(* a.Store.*(..))"

    assert before("#{calls} && within(a.Shop)") == [2]
    assert before("#{calls} && within(a.Store)") == []
    assert before("#{calls} && withincode(* open())") == [2]
    assert before("#{calls} && withincode(* own())") == []
    assert before("#{calls} && this(a.Shop) && target(a.Store)") == [2]
    assert before("#{calls} && target(a.Shop)") == []
    assert before("call(* *(..)) && target(java.lang.Object)") == [2]
    assert before("call(a.Store.new(..)) && args(int)") == [3]
    assert before("set(* *) && args(int)") == [5]
    assert before("set(* *) && args(java.lang.String)") == []
    assert before("#{calls} && cflow(execution(* own()))") == [{2, :possible}]
    assert before("within(a.Shop) && !call(* *(..)) && !handler(*)") == [3, 4, 5]
  end

  test "only advice before a handler runs, and only what fits what is returned" do
    advice = fn type, pointcut, descriptor, values ->
      annotation = %{
        "type" => @annotations <> type,
        "values" => Map.put(values, "value", pointcut)
      }

      [
        class("x.Log", %{"annotations" => [annotation("Aspect")]}),
        Element.new("function", "app", "x.Log#advice#{descriptor}",
          parent: SdmapSpec.Id.element_id("unit", "app", "x.Log"),
          attributes: %{
            "descriptor" => descriptor,
            "access" => ["public"],
            "annotations" => [annotation],
            "parameter_names" => if(values == %{}, do: [], else: ["made"])
          }
        )
      ]
    end

    assert at_open(advice.("After", "handler(*) || get(* *)", "()V", %{})) == [4]

    returning = %{"returning" => "made"}

    assert at_open(advice.("AfterReturning", "within(a.Shop)", "(La/Store;)V", returning)) == [3]
  end

  test "what the classes do not tell about a library is possible or named" do
    assert before("call(final * java.util.UUID.*(..))") == [{1, :possible}]
    assert before("call(static * java.util.UUID.*(..))") == [1]

    files = xml("", ~s(<aspect name="x.Log"/>))

    places = fn _ ->
      [call(1, "lib.Client", "send", "()V"), access(2, :get, "lib.Client", "url", "I")]
    end

    advice = aspect("x.Log", "call(@lib.Remote * *(..))")
    result = select(files, [advice, shop("a.Shop")], places)

    assert steps(result) == []

    assert [%{reasons: ["the annotations of the methods of libraries are not known"]}] =
             result.selected
  end

  test "the order of the classes and places does not change what is found" do
    turned = &Enum.reverse(places(&1))
    files = xml("", ~s(<aspect name="x.Log"/>))
    elements = List.flatten([aspect("x.Log", "within(a.Shop)") | shops()])

    assert steps(select(files, elements, &places/1)) ==
             steps(select(files, Enum.reverse(elements), turned))
  end

  test "what cannot be read is named" do
    entity = ~s(<!DOCTYPE a [<!ENTITY e "x">]><aspectj/>)

    advice =
      xml(
        "",
        ~s(<concrete-aspect name="x.Made"><before pointcut="within(a..*\)"/></concrete-aspect>)
      )

    assert LoadTime.read([{"META-INF/aop.xml", entity}, {"org/aspectj/aop.xml", advice}]).unread ==
             ["META-INF/aop.xml (entity_declaration)", "<before> of x.Made"]

    result = select(xml("", ~s(<aspect name="x.Log"/>)), aspect("x.Log", "execution(("))
    assert [{%{expression: "execution(("}, _}] = result.failed
  end
end
