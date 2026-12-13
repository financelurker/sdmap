# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmSpring.WarTest do
  use ExUnit.Case, async: true

  alias SdmSdk.Analyzer.{Input, SnapshotSource}
  alias SdmSdk.Element
  alias SdmSpring.{Analyzer, Xml}

  doctest SdmSpring.Xml
  doctest SdmSpring.War

  @web_xml """
  <?xml version="1.0" encoding="UTF-8"?>
  <web-app xmlns="http://xmlns.jcp.org/xml/ns/javaee" version="4.0">
    <listener>
      <listener-class>org.springframework.web.context.ContextLoaderListener</listener-class>
    </listener>
    <servlet>
      <servlet-name>dispatcher</servlet-name>
      <servlet-class>org.springframework.web.servlet.DispatcherServlet</servlet-class>
    </servlet>
    <servlet-mapping>
      <servlet-name>dispatcher</servlet-name>
      <url-pattern>/app/*</url-pattern>
    </servlet-mapping>
  </web-app>
  """

  @root_context """
  <beans xmlns="http://www.springframework.org/schema/beans">
    <import resource="classpath:services.xml"/>
  </beans>
  """

  @services """
  <beans xmlns="http://www.springframework.org/schema/beans">
    <bean id="orderService" class="org.example.legacy.OrderService">
      <property name="region" value="${region}"/>
    </bean>
  </beans>
  """

  @dispatcher """
  <beans xmlns="http://www.springframework.org/schema/beans"
         xmlns:context="http://www.springframework.org/schema/context">
    <context:component-scan base-package="org.example.legacy"/>
    <bean name="/orders" class="org.example.legacy.OrderController">
      <property name="orderService" ref="orderService"/>
    </bean>
  </beans>
  """

  defp war(files) do
    {:ok, {_, bytes}} =
      :zip.create(~c"app.war", for({name, content} <- files, do: {~c"#{name}", content}), [
        :memory
      ])

    bytes
  end

  defp files do
    [
      {"WEB-INF/web.xml", @web_xml},
      {"WEB-INF/applicationContext.xml", @root_context},
      {"WEB-INF/dispatcher-servlet.xml", @dispatcher},
      {"WEB-INF/classes/services.xml", @services},
      {"WEB-INF/classes/application.properties", "region=eu\n"}
    ]
  end

  defp elements do
    artifact =
      Element.new("artifact", "app", "artifact",
        attributes: %{"layout" => "war", "sha256" => String.duplicate("a", 64)}
      )

    package = Element.new("package", "app", "org.example.legacy", parent: artifact.id)

    class = fn name, attrs ->
      Element.new("class", "app", "org.example.legacy." <> name,
        parent: package.id,
        attributes: Map.merge(%{"super" => "java.lang.Object"}, attrs)
      )
    end

    method = fn owner, sig, attrs ->
      Element.new("method", "app", owner.key <> "#" <> sig, parent: owner.id, attributes: attrs)
    end

    controller =
      class.("OrderController", %{
        "super" => "org.springframework.web.servlet.mvc.AbstractController"
      })

    service = class.("OrderService", %{})

    annotated =
      class.("AnnotatedController", %{
        "annotations" => [
          %{"type" => "org.springframework.stereotype.Controller", "values" => %{}}
        ]
      })

    [
      artifact,
      package,
      controller,
      service,
      annotated,
      method.(
        controller,
        "handleRequestInternal(Ljavax/servlet/http/HttpServletRequest;Ljavax/servlet/http/HttpServletResponse;)Lorg/springframework/web/servlet/ModelAndView;",
        %{"access" => ["protected"]}
      ),
      method.(annotated, "legacy()Ljava/lang/String;", %{
        "access" => ["public"],
        "annotations" => [
          %{
            "type" => "org.springframework.web.bind.annotation.RequestMapping",
            "values" => %{
              "value" => ["/legacy"],
              "method" => [
                %{
                  "constant" => "GET",
                  "enum" => "org.springframework.web.bind.annotation.RequestMethod"
                }
              ]
            }
          }
        ]
      })
    ]
  end

  defp analyze(bytes, elements \\ elements()) do
    source = %SnapshotSource{
      id: "app",
      type: "jar",
      mode: :frozen,
      items: [%{key: "artifact", sha256: "", size: byte_size(bytes), origin: "x", revision: "r"}]
    }

    input = %Input{
      sources: [source],
      read: fn "app", "artifact" -> {:ok, bytes} end,
      elements: elements,
      links: [],
      options: %{}
    }

    {:ok, c} = Analyzer.analyze(input)
    c
  end

  defp names(c, elements \\ elements()), do: Map.new(elements ++ c.elements, &{&1.id, &1.key})

  test "prefixes endpoints with the dispatcher's path and finds URL handler beans" do
    c = analyze(war(files()))
    n = names(c)

    endpoints = for e <- c.elements, e.type == "http_endpoint", do: e.key
    assert Enum.sort(endpoints) == ["ANY /app/orders", "GET /app/legacy"]

    exposes = for l <- c.links, l.type == "exposes", do: {n[l.from], n[l.to]}

    assert {"org.example.legacy.OrderController#handleRequestInternal(" <> _, "ANY /app/orders"} =
             Enum.find(exposes, &(elem(&1, 1) == "ANY /app/orders"))
  end

  test "marks XML beans, links their references and the keys they read" do
    c = analyze(war(files()))
    n = names(c)

    stereotypes =
      for e <- c.enrichments, s = get_in(e.attributes, ["spring", "stereotypes"]), into: %{} do
        {n[e.element], s}
      end

    assert stereotypes["org.example.legacy.OrderService"] == ["xml_bean"]
    assert stereotypes["org.example.legacy.OrderController"] == ["controller", "xml_bean"]
    assert stereotypes["org.example.legacy.AnnotatedController"] == ["controller"]

    links =
      for l <- c.links, l.type in ["injects", "reads_config"], do: {l.type, n[l.from], n[l.to]}

    assert {"injects", "org.example.legacy.OrderController", "org.example.legacy.OrderService"} in links
    assert {"reads_config", "org.example.legacy.OrderService", "region"} in links
    assert c.diagnostics == []
  end

  test "reports a missing context file and an XML file with entities, and goes on" do
    files =
      files()
      |> List.keydelete("WEB-INF/applicationContext.xml", 0)
      |> List.keyreplace("WEB-INF/dispatcher-servlet.xml", 0, {
        "WEB-INF/dispatcher-servlet.xml",
        ~s(<!DOCTYPE beans [<!ENTITY a "aaaa">]><beans>&a;</beans>)
      })

    c = analyze(war(files))

    assert [
             %{
               code: :missing_context_file,
               location: %{"entry" => "WEB-INF/applicationContext.xml"}
             },
             %{code: :skipped_xml, location: %{"entry" => "WEB-INF/dispatcher-servlet.xml"}}
           ] = Enum.sort_by(c.diagnostics, & &1.code)

    # The annotated controller still gets the servlet prefix.
    assert "GET /app/legacy" in for(e <- c.elements, e.type == "http_endpoint", do: e.key)
  end

  test "without web.xml there is no prefix" do
    c = analyze(war(List.keydelete(files(), "WEB-INF/web.xml", 0)))
    assert for(e <- c.elements, e.type == "http_endpoint", do: e.key) == ["GET /legacy"]
  end

  describe "XML reader" do
    test "refuses entity declarations and never loads external DTDs" do
      assert {:error, :entity_declaration} = Xml.parse(~s(<!DOCTYPE a [<!ELEMENT a ANY>]><a/>))

      external =
        ~s(<!DOCTYPE web-app PUBLIC "-//Sun Microsystems, Inc.//DTD Web Application 2.3//EN" ) <>
          ~s("http://java.sun.com/dtd/web-app_2_3.dtd"><web-app><x>1</x></web-app>)

      assert {:ok, %{name: "web-app", children: [%{name: "x", text: "1"}]}} = Xml.parse(external)
    end

    test "limits depth and reports malformed documents" do
      deep = String.duplicate("<a>", 100) <> String.duplicate("</a>", 100)
      assert {:error, :too_deep} = Xml.parse(deep)
      assert {:error, :malformed} = Xml.parse("<a><b></a>")
      assert {:error, :malformed} = Xml.parse("")
    end
  end
end
