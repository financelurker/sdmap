# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.XmlAopTest do
  use ExUnit.Case, async: true

  import SdmapSpring.TestHelper

  alias SdmapSdk.Element
  alias SdmapSpring.Analyzer

  @jar Path.expand("../../jar/test/fixtures/aop-app/aop-app.jar", __DIR__)
  @a "io.sdmap.aop."
  @service @a <> "service.OrderService"
  @import_resource "org.springframework.context.annotation.ImportResource"
  @interceptor "invoke(Lorg/aopalliance/intercept/MethodInvocation;)Ljava/lang/Object;"
  @before "before(Ljava/lang/reflect/Method;[Ljava/lang/Object;Ljava/lang/Object;)V"

  # Beside the classes of the aop app: one whose methods XML names as
  # advice, and advice of Spring's AOP API.
  defp elements do
    app = Enum.find(aop_app_elements(), &(&1.key == @a <> "AopApplication"))

    class = fn name, interfaces, methods ->
      unit = %{
        app
        | id: name,
          key: name,
          name: name,
          attributes: %{"kind" => "class", "access" => ["public"], "interfaces" => interfaces}
      }

      [unit | for({signature, parameters} <- methods, do: method(unit, signature, parameters))]
    end

    extra =
      class.("x.Pojo", [], [
        {"go()V", []},
        {"go(I)V", ["int"]},
        {"took(Ljava/lang/String;)V", ["java.lang.String"]}
      ]) ++
        class.("x.Around", ["org.aopalliance.intercept.MethodInterceptor"], [
          {@interceptor, ["org.aopalliance.intercept.MethodInvocation"]}
        ]) ++
        class.("x.Before", ["org.springframework.aop.MethodBeforeAdvice"], [
          {@before, ["java.lang.reflect.Method", "java.lang.Object[]", "java.lang.Object"]}
        ]) ++ class.("x.Plain", [], [])

    annotations =
      &[%{"type" => @import_resource, "values" => %{"value" => ["classpath:ctx.xml"]}} | &1]

    extra ++
      Enum.map(aop_app_elements(), fn
        %{id: id} = e when id == app.id ->
          %{e | attributes: Map.update!(e.attributes, "annotations", annotations)}

        e ->
          e
      end)
  end

  defp method(class, signature, parameters) do
    [name, descriptor] = String.split(signature, "(")

    Element.new("function", class.source, "#{class.key}##{signature}",
      parent: class.id,
      name: name,
      layers: ["java"],
      attributes: %{
        "kind" => "method",
        "access" => ["public"],
        "descriptor" => "(" <> descriptor,
        "parameters" => parameters,
        "parameter_names" => ["value"]
      }
    )
  end

  defp beans(body, attributes \\ "") do
    """
    <beans xmlns="http://www.springframework.org/schema/beans"
           xmlns:aop="http://www.springframework.org/schema/aop"
           xmlns:tx="http://www.springframework.org/schema/tx" #{attributes}>
      <bean id="pojo" class="x.Pojo"/>
      <bean id="around" class="x.Around"/>
      <bean id="before" class="x.Before"/>
      <bean id="plain" class="x.Plain"/>
      #{body}
    </beans>
    """
  end

  # The app with ctx.xml: its links from advice in XML and from the
  # interceptor of transactions, as {from, to} => attributes, and the
  # warnings about them.
  defp analyze(xml, elements \\ elements()) do
    {:ok, entries} = :zip.unzip(File.read!(@jar), [:memory])
    entries = entries ++ [{~c"BOOT-INF/classes/ctx.xml", xml}]
    {:ok, {_, bytes}} = :zip.create(~c"aop-app.jar", entries, [:memory])
    {:ok, c} = Analyzer.analyze(%{input(bytes, elements) | links: aop_app().links})
    n = Map.new(elements ++ c.elements, &{&1.id, label(&1)})

    links =
      for l <- c.links,
          l.type == "intercepts",
          from = n[l.from],
          from == "aspect spring transaction" or String.starts_with?(from, "x."),
          into: %{},
          do: {{from, n[l.to]}, l.attributes}

    # An interceptor that is a bean and nothing more is not read yet.
    messages =
      for d <- c.diagnostics,
          d.message =~ "x." or String.ends_with?(d.location["entry"] || "", "ctx.xml"),
          not (d.message =~ "not read yet"),
          do: d.message

    {links, messages}
  end

  # The advice that runs round `find` of the order service, by name.
  defp at_find(links) do
    for {{from, to}, a} <- links,
        to == @service <> "#find(Ljava/lang/String;)Ljava/lang/String;",
        into: %{} do
      {from |> String.split("(") |> hd(), a}
    end
  end

  @find "execution(* io.sdmap.aop.service.OrderService.find(..))"

  test "each kind of advice of an <aop:aspect> names a method of its bean" do
    for {element, phase} <- [
          {"before", "before"},
          {"around", "around"},
          {"after-returning", "after_returning"},
          {"after-throwing", "after_throwing"},
          {"after", "after"}
        ] do
      {links, []} =
        analyze(
          beans("""
          <aop:config>
            <aop:aspect ref="pojo" order="3">
              <aop:#{element} method="go" pointcut="#{@find}"/>
            </aop:aspect>
          </aop:config>
          """)
        )

      # Of the two methods with the name, the one without parameters.
      assert [{{"x.Pojo#go()V", _}, attributes}] = Map.to_list(links)

      assert %{"phase" => ^phase, "order" => 3, "pattern" => @find, "binding" => "pattern"} =
               attributes

      refute attributes["heuristic"]
    end
  end

  test "<aop:pointcut> is found beside and inside an aspect, and binds parameters" do
    {links, []} =
      analyze(
        beans("""
        <aop:config>
          <aop:pointcut id="outer" expression="#{@find}"/>
          <aop:aspect ref="pojo">
            <aop:pointcut id="inner" expression="#{@find} and args(value)"/>
            <aop:before method="go" pointcut-ref="outer"/>
            <aop:after-returning method="took" pointcut-ref="inner"/>
          </aop:aspect>
        </aop:config>
        """)
      )

    assert %{"x.Pojo#go" => %{"phase" => "before"}, "x.Pojo#took" => returned} = at_find(links)
    assert %{"phase" => "after_returning"} = returned
  end

  test "an <aop:advisor> runs the method of its advice" do
    {links, []} =
      analyze(
        beans("""
        <aop:config>
          <aop:advisor advice-ref="around" pointcut="#{@find}" order="1"/>
          <aop:advisor advice-ref="before" pointcut="#{@find}" order="2"/>
        </aop:config>
        """)
      )

    assert %{
             "x.Around#invoke" => %{"phase" => "around", "order" => 1},
             "x.Before#before" => %{"phase" => "before", "order" => 2}
           } = at_find(links)
  end

  test "advice of a profile is possible" do
    config = ~s[<aop:config><aop:advisor advice-ref="around" pointcut="#{@find}"/></aop:config>]

    for xml <- [
          beans(config, ~s(profile="old")),
          beans(~s(<beans profile="old">#{config}</beans>))
        ] do
      {links, []} = analyze(xml)
      assert %{"x.Around#invoke" => %{"heuristic" => true}} = at_find(links)
    end
  end

  @config ~s[<aop:config><aop:advisor advice-ref="tx" pointcut="within(#{@service})"/></aop:config>]

  test "<tx:advice> gives each method the settings of the name that fits best" do
    {links, []} =
      analyze(
        beans("""
        <tx:advice id="tx" transaction-manager="orders">
          <tx:attributes>
            <tx:method name="*" propagation="REQUIRES_NEW" timeout="5" rollback-for="B, A"/>
            <tx:method name="f*" read-only="true"/>
          </tx:attributes>
        </tx:advice>
        #{@config}
        """)
      )

    settings =
      for {{"aspect spring transaction", to}, a} <- links, String.contains?(to, "#"), into: %{} do
        assert %{"phase" => "around", "binding" => "pattern", "stage" => "invocation"} = a
        {to |> String.split(["#", "("]) |> Enum.at(1), a["transaction"]}
      end

    new = %{
      "manager" => "orders",
      "propagation" => "requires_new",
      "rollback_for" => ["A", "B"],
      "timeout" => 5
    }

    assert %{"find" => %{"manager" => "orders", "read_only" => true}, "place" => ^new} = settings
    # Neither the private method nor the final one is behind the proxy.
    assert Enum.sort(Map.keys(settings)) == ["find", "place"]
  end

  test "a method whose name <tx:advice> does not have gets no transaction" do
    {links, []} =
      analyze(
        beans("""
        <tx:advice id="tx"><tx:attributes><tx:method name="place"/></tx:attributes></tx:advice>
        #{@config}
        """)
      )

    assert [{{"aspect spring transaction", to}, attributes}] = Map.to_list(links)
    assert to =~ "#place("
    refute Map.has_key?(attributes, "transaction")
  end

  test "what XML names but nobody knows gives a warning, the rest is linked" do
    {links, messages} =
      analyze(
        beans("""
        <tx:advice id="annotated"/>
        <aop:config>
          <aop:aspect ref="nobody"><aop:before method="go" pointcut="#{@find}"/></aop:aspect>
          <aop:aspect ref="pojo">
            <aop:before method="stop" pointcut="#{@find}"/>
            <aop:before method="go" pointcut-ref="nowhere"/>
            <aop:before method="took" pointcut="execution("/>
            <aop:after method="go" pointcut="#{@find}"/>
          </aop:aspect>
          <aop:advisor advice-ref="plain" pointcut="#{@find}"/>
          <aop:advisor advice-ref="annotated" pointcut="#{@find}"/>
        </aop:config>
        """)
      )

    assert %{"x.Pojo#go" => %{"phase" => "after"}} = at_find(links)

    for part <- [
          ~s(the bean "nobody"),
          ~s(the method "stop"),
          ~s(the pointcut "nowhere"),
          "does not parse",
          "the advice x.Plain",
          ~s(<tx:advice id="annotated">)
        ],
        do: assert(Enum.count(messages, &(&1 =~ part)) == 1, part)

    assert length(messages) == 6
  end

  test "a broken file is reported and links nothing" do
    assert {links, [_ | _]} = analyze("<beans><aop:config>")
    assert links == %{}
  end

  test "two builds and another order of the elements give the same" do
    xml =
      beans("""
      <tx:advice id="tx"><tx:attributes><tx:method name="*"/></tx:attributes></tx:advice>
      #{@config}
      <aop:config><aop:advisor advice-ref="around" pointcut="within(io.sdmap.aop..*)"/></aop:config>
      """)

    assert analyze(xml) == analyze(xml, Enum.reverse(elements()))
  end
end
