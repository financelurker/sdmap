# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.AdvisorsTest do
  use ExUnit.Case, async: true

  import SdmapSpring.TestHelper

  alias SdmapSdk.Aspect.Index
  alias SdmapSpring.Analyzer

  @jar Path.expand("../../jar/test/fixtures/advisors-app/advisors-app.jar", __DIR__)
  @a "io.sdmap.advisors."
  @everywhere %{
    "represented_by" => %{"framework" => "spring"},
    "methods" => %{"access_none" => ~w(final private static), "initializers" => false}
  }
  # Objects of beans that no component represents, and the method that a
  # bean inherits from a class that is none.
  @beyond ["byhand.BackDoor", "byhand.FrontDoor", "stock.Counter#count"]

  # What the advice of each advisor intercepts: by the name of the `@Bean`
  # method whose lambda it is, or of the class; the targets without package
  # and descriptor, with the attributes of the links.
  defp analyze(input \\ advisors_app()) do
    {:ok, c} = Analyzer.analyze(input)
    n = Map.new(input.elements ++ c.elements, &{&1.id, label(&1)})

    links =
      for l <- c.links, l.type == "intercepts", reduce: %{} do
        links ->
          target = {short(n[l.to]), l.attributes}

          Map.update(
            links,
            advice(n[l.from]),
            Map.new([target]),
            &Map.new([target | Map.to_list(&1)])
          )
      end

    {links, c}
  end

  defp short(label), do: label |> String.replace(@a, "") |> String.split("(") |> hd()

  defp advice(label) do
    case String.split(short(label), "$") do
      [config, bean, _] when config in ~w(AdvisorConfig#lambda byhand.ByHandConfig#lambda) -> bean
      _ -> label |> short() |> String.split("#") |> hd()
    end
  end

  defp targets(links, advice), do: links[advice] |> Map.keys() |> Enum.sort()

  # The app with other files, by the end of their names.
  defp with_files(files, elements \\ advisors_app_elements()) do
    {:ok, entries} = :zip.unzip(File.read!(@jar), [:memory])

    entries =
      for {name, bytes} <- entries do
        {name,
         Enum.find_value(files, bytes, fn {n, b} -> String.ends_with?("#{name}", n) && b end)}
      end

    {:ok, {_, bytes}} = :zip.create(~c"advisors-app.jar", entries, [:memory])
    analyze(%{input(bytes, elements) | links: advisors_app().links})
  end

  defp beans(body),
    do: ~s(<beans xmlns="http://www.springframework.org/schema/beans">#{body}</beans>)

  defp messages(c, code), do: for(d <- c.diagnostics, d.code == code, do: d.message)

  test "each kind of pointcut selects its methods" do
    {links, _c} = analyze()

    for {advisor, targets, pattern} <- [
          {"expression", ["Orders#find"], "execution(* io.sdmap.advisors.Orders.find(..))"},
          {"expressionAdvisor", ["Carts"], "within(io.sdmap.advisors.Carts)"},
          {"helped", ["Carts"], "within(io.sdmap.advisors.Carts)"},
          {"methodAnnotation", ["Orders#find"], "@io.sdmap.advisors.Marked"},
          {"classAnnotation", ["Carts"], "@io.sdmap.advisors.Marked"},
          {"names", ["Carts#fill", "Orders#save", "Orders#saveAll"], "save*, fill"},
          {"regexp", ["Orders#save"], ".*Orders[.]save"},
          {"union", ["Carts#fill", "Orders"], "within(io.sdmap.advisors.Orders) or fill"},
          {"intersection", ["Orders#find"], "within(io.sdmap.advisors.Orders) and find"}
        ] do
      assert targets(links, advisor) == targets, advisor

      for {_, attributes} <- links[advisor] do
        assert %{"phase" => "around", "mechanism" => "proxy", "stage" => "invocation"} =
                 attributes

        assert attributes["pattern"] == pattern
        refute attributes["heuristic"]
        refute attributes["proceeds"]
      end
    end

    assert links["expressionAdvisor"]["Carts"]["order"] == 7
  end

  test "an advisor without a pointcut advises every bean, by one link" do
    {links, _c} = analyze()
    assert targets(links, "everything") == ["artifact" | @beyond]
    attributes = links["everything"]["artifact"]
    assert attributes["binding"] == "global"
    assert attributes["scope"] == @everywhere
    refute attributes["heuristic"]
    refute attributes["pattern"]
  end

  test "where code decides, every bean is possible, by one link" do
    {links, c} = analyze()

    for {advisor, pattern} <- [
          {"OwnAdvisor", @a <> "OwnAdvisor.matches"},
          {"ownPointcut", @a <> "OwnPointcut.matches"},
          {"computedPointcut", nil}
        ] do
      assert targets(links, advisor) == ["artifact" | @beyond], advisor
      attributes = links[advisor]["artifact"]
      assert %{"binding" => "pattern", "heuristic" => true} = attributes
      assert attributes["scope"] == @everywhere
      assert attributes["pattern"] == pattern
    end

    assert [message] = messages(c, :unresolved_pointcut)
    assert message =~ "computedPointcut has a pointcut that the code computes"
  end

  test "the link for every bean stands for the methods of its repositories, too" do
    {_links, c} = analyze()
    elements = advisors_app_elements() ++ c.elements
    index = Index.new(Map.new(elements, &{&1.id, &1}), c.links)
    load = Enum.find(elements, &String.starts_with?(&1.key, @a <> "stock.Stock#load("))
    assert length(Index.interceptors(index, load.id)) == 4
  end

  test "each kind of advice has its phase" do
    {links, c} = analyze()

    for {advice, phase, proceeds} <- [
          {"Advices$Before", "before", nil},
          {"Advices$Returned", "after_returning", nil},
          {"Advices$Failed", "after_throwing", nil},
          {"Advices$Off", "around", "never"},
          {"Advices$Injected", "around", nil}
        ] do
      assert %{"Orders" => %{"phase" => ^phase} = attributes} = links[advice], advice
      assert attributes["proceeds"] == proceeds
    end

    unknown = "computedAdvice has an advice that is not known"
    assert Enum.any?(messages(c, :aspect_not_supported), &(&1 =~ unknown))
  end

  test "around advice has a step where it goes on, also as a lambda" do
    {_links, c} = analyze()
    n = Map.new(advisors_app_elements(), &{&1.id, label(&1)})

    going_on =
      for %{attributes: %{"steps" => steps}} = e <- c.enrichments,
          %{"kind" => "proceed"} <- steps,
          do: advice(n[e.element])

    assert "Advices$Injected" in going_on
    assert "expression" in going_on
    refute "Advices$Off" in going_on
  end

  test "an advisor in XML gives the same, by constructor arguments and properties" do
    {links, _c} = analyze()

    assert %{"Orders#save" => %{"phase" => "around", "order" => 3}} = links["Advices$InXml"]

    {links, _c} =
      with_files(%{
        "advisors.xml" =>
          beans("""
          <bean id="advice" class="io.sdmap.advisors.Advices$InXml"/>
          <bean id="named" class="org.springframework.aop.support.NameMatchMethodPointcutAdvisor">
            <property name="advice" ref="advice"/>
            <property name="mappedNames"><list><value>fill</value><value>find</value></list></property>
          </bean>
          """)
      })

    assert targets(links, "Advices$InXml") == ["Carts#fill", "Orders#find"]
  end

  test "an advice bean that does not exist, and a broken file, link nothing" do
    advisor =
      ~s[<bean id="lost" class="org.springframework.aop.support.DefaultPointcutAdvisor">] <>
        ~s[<property name="advice" ref="nobody"/></bean>]

    {links, c} = with_files(%{"advisors.xml" => beans(advisor)})
    refute links["Advices$InXml"]
    assert Enum.any?(messages(c, :aspect_not_supported), &(&1 =~ "advisors.xml: lost has"))

    {links, c} = with_files(%{"advisors.xml" => "<beans><bean"})
    refute links["Advices$InXml"]
    assert targets(links, "expression") == ["Orders#find"]
    assert Enum.any?(c.diagnostics, &(&1.code == :skipped_xml))
  end

  test "a BeanNameAutoProxyCreator advises the beans it names, in the order of its interceptors" do
    {links, _c} = analyze()

    for {interceptor, order} <- [{"second", 1}, {"first", 2}],
        door <- ["byhand.AtticDoor", "byhand.CellarDoor"] do
      assert %{"pattern" => "bean(cellar*) || bean(attic)", "order" => ^order} =
               attributes = links[interceptor][door]

      refute attributes["heuristic"]
    end

    assert targets(links, "second") == ["byhand.AtticDoor", "byhand.CellarDoor"]
  end

  test "a ProxyFactoryBean and a ProxyFactory advise the object they wrap" do
    {links, c} = analyze()

    # A JDK proxy reaches what the interface has, and close() is not in it.
    assert %{"binding" => "registration"} = front = links["first"]["byhand.FrontDoor#open"]
    refute front["heuristic"]
    refute front["order"]
    assert targets(links, "back") == ["byhand.BackDoor#open"]

    # A bean of its own also runs without the proxy.
    assert %{"byhand.SharedDoor#open" => %{"heuristic" => true}} = links["shared"]

    lost = "lost is a proxy for an object that is not known; it is not linked"
    unused = "unused is an interceptor that no advisor or proxy in the map has"

    for part <- [lost, unused],
        do: assert(Enum.any?(messages(c, :aspect_not_supported), &(&1 =~ part)))
  end

  test "addAdvice at a place puts the advice there" do
    {:ok, c} = Analyzer.analyze(advisors_app())
    n = Map.new(advisors_app_elements(), &{&1.id, short(label(&1))})

    assert [{1, "never"}, {2, nil}] ==
             Enum.sort(
               for l <- c.links,
                   l.type == "intercepts",
                   n[l.to] == "byhand.BackDoor#open",
                   l.attributes["binding"] == "registration",
                   do: {l.attributes["order"], l.attributes["proceeds"]}
             )
  end

  test "proxies by hand in XML give the same" do
    {links, c} =
      with_files(%{
        "advisors.xml" =>
          beans("""
          <bean id="around" class="io.sdmap.advisors.Advices$InXml"/>
          <bean id="off" class="io.sdmap.advisors.Advices$Off"/>
          <bean id="side" class="org.springframework.aop.framework.ProxyFactoryBean">
            <property name="target"><bean class="io.sdmap.advisors.byhand.SideDoor"/></property>
            <property name="proxyTargetClass" value="true"/>
            <property name="interceptorNames"><list><value>around</value><value>nobody</value></list></property>
          </bean>
          <bean class="org.springframework.aop.framework.autoproxy.BeanNameAutoProxyCreator">
            <property name="beanNames" value="orders, carts"/>
            <property name="interceptorNames" value="around"/>
          </bean>
          """)
      })

    assert targets(links, "Advices$InXml") == ["Carts", "Orders", "byhand.SideDoor"]
    side = links["Advices$InXml"]["byhand.SideDoor"]
    assert side["binding"] == "registration"
    refute side["heuristic"]

    assert Enum.any?(
             messages(c, :aspect_not_supported),
             &(&1 =~ "side has an interceptor that is not")
           )
  end

  test "without a bean that creates proxies, each advisor gives a warning" do
    elements =
      Enum.reject(
        advisors_app_elements(),
        &(&1.type == "library" and &1.attributes["artifact"] == "aspectjweaver")
      )

    {links, c} = with_files(%{}, elements)
    # Proxies by hand need none.
    assert Enum.sort(Map.keys(links)) == ~w(back first second shared)
    # Those of the @Bean methods, the class and the one in XML.
    assert length(messages(c, :aspect_not_enabled)) == 20

    creator =
      beans("""
      <bean class="org.springframework.aop.framework.autoproxy.DefaultAdvisorAutoProxyCreator">
        <property name="proxyTargetClass" value="true"/>
      </bean>
      """)

    {links, c} = with_files(%{"advisors.xml" => creator}, elements)
    assert targets(links, "expression") == ["Orders#find"]
    assert messages(c, :aspect_not_enabled) == []
  end

  test "another order of the elements gives the same" do
    elements = advisors_app_elements()
    {:ok, one} = Analyzer.analyze(advisors_app())
    {:ok, two} = Analyzer.analyze(advisors_app(Enum.reverse(elements)))
    assert Enum.sort(one.links) == Enum.sort(two.links)
    assert Enum.sort(one.diagnostics) == Enum.sort(two.diagnostics)
  end
end
