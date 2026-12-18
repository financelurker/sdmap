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

  defp names(c, elements \\ elements()),
    do: Map.new(elements ++ c.elements, &{&1.id, SdmSpring.TestHelper.label(&1)})

  test "prefixes endpoints with the dispatcher's path and finds URL handler beans" do
    c = analyze(war(files()))
    n = names(c)

    endpoints = for e <- c.elements, e.type == "operation", do: e.name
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
    assert "GET /app/legacy" in for(e <- c.elements, e.type == "operation", do: e.name)
  end

  @filter_mappings """
    <filter>
      <filter-name>audit</filter-name>
      <filter-class>org.example.legacy.AuditFilter</filter-class>
    </filter>
    <filter-mapping>
      <filter-name>audit</filter-name>
      <url-pattern>/app/orders</url-pattern>
    </filter-mapping>
    <filter>
      <filter-name>encoding</filter-name>
      <filter-class>org.example.legacy.EncodingFilter</filter-class>
    </filter>
    <filter-mapping>
      <filter-name>encoding</filter-name>
      <servlet-name>dispatcher</servlet-name>
    </filter-mapping>
    <filter>
      <filter-name>security</filter-name>
      <filter-class>org.springframework.web.filter.DelegatingFilterProxy</filter-class>
    </filter>
  </web-app>
  """

  test "web.xml maps filters by URL pattern or by the dispatcher servlet" do
    web_xml = String.replace(@web_xml, "</web-app>\n", @filter_mappings)
    files = List.keyreplace(files(), "WEB-INF/web.xml", 0, {"WEB-INF/web.xml", web_xml})

    filter = fn name ->
      class =
        Element.new("class", "app", "org.example.legacy." <> name,
          attributes: %{
            "super" => "java.lang.Object",
            "interfaces" => ["javax.servlet.Filter"],
            "kind" => "class"
          }
        )

      method =
        Element.new(
          "method",
          "app",
          class.key <>
            "#doFilter(Ljavax/servlet/ServletRequest;Ljavax/servlet/ServletResponse;" <>
            "Ljavax/servlet/FilterChain;)V",
          parent: class.id,
          attributes: %{"access" => ["public"]}
        )

      [class, method]
    end

    elements = elements() ++ filter.("AuditFilter") ++ filter.("EncodingFilter")
    c = analyze(war(files), elements)
    n = names(c, elements)

    links =
      for l <- c.links, l.type == "intercepts" do
        {n[l.from] |> String.split("#") |> hd(), n[l.to], l.attributes["binding"],
         l.attributes["pattern"]}
      end

    assert Enum.sort(links) == [
             {"org.example.legacy.AuditFilter", "ANY /app/orders", "pattern", "/app/orders"},
             {"org.example.legacy.EncodingFilter", "ANY /app/orders", "registration", nil},
             {"org.example.legacy.EncodingFilter", "GET /app/legacy", "registration", nil}
           ]
  end

  test "without web.xml there is no prefix" do
    c = analyze(war(List.keydelete(files(), "WEB-INF/web.xml", 0)))
    assert for(e <- c.elements, e.type == "operation", do: e.name) == ["GET /legacy"]
  end

  @views """
  <beans xmlns="http://www.springframework.org/schema/beans"
         xmlns:mvc="http://www.springframework.org/schema/mvc">
    <bean class="org.springframework.web.servlet.view.InternalResourceViewResolver">
      <property name="prefix" value="/WEB-INF/views/"/>
      <property name="suffix" value=".jsp"/>
    </bean>
    <bean class="org.springframework.web.servlet.view.UrlBasedViewResolver"
          p:prefix="${view.prefix}" p:suffix=".jsp"
          xmlns:p="http://www.springframework.org/schema/p"/>
    <mvc:view-resolvers><mvc:jsp/></mvc:view-resolvers>
  </beans>
  """

  # A minimal class file: `class` with one method `name` + `descriptor`
  # that loads the string constant `string` and returns it.
  defp class_file(class, name, descriptor, string) do
    utf8 = fn s -> <<1, byte_size(s)::16, s::binary>> end

    pool = [
      utf8.(String.replace(class, ".", "/")),
      <<7, 1::16>>,
      utf8.("java/lang/Object"),
      <<7, 3::16>>,
      utf8.(name),
      utf8.(descriptor),
      utf8.("Code"),
      utf8.(string),
      <<8, 8::16>>
    ]

    code = <<0x12, 9, 0xB0>>
    code_attr = <<1::16, 3::16, byte_size(code)::32, code::binary, 0::16, 0::16>>

    IO.iodata_to_binary([
      <<0xCAFEBABE::32, 0::16, 52::16, length(pool) + 1::16>>,
      pool,
      <<0x21::16, 2::16, 4::16, 0::16, 0::16, 1::16>>,
      <<0x04::16, 5::16, 6::16, 1::16, 7::16, byte_size(code_attr)::32, code_attr::binary>>,
      <<0::16>>
    ])
  end

  defp web_files do
    handler =
      class_file(
        "org.example.legacy.OrderController",
        "handleRequestInternal",
        "(Ljavax/servlet/http/HttpServletRequest;Ljavax/servlet/http/HttpServletResponse;)Lorg/springframework/web/servlet/ModelAndView;",
        "orders/list"
      )

    annotated =
      class_file(
        "org.example.legacy.AnnotatedController",
        "legacy",
        "()Ljava/lang/String;",
        "legacy"
      )

    files()
    |> List.keyreplace("WEB-INF/dispatcher-servlet.xml", 0, {
      "WEB-INF/dispatcher-servlet.xml",
      String.replace(@dispatcher, "</beans>", "<import resource=\"views.xml\"/></beans>")
    })
    |> Kernel.++([
      {"WEB-INF/views.xml", @views},
      {"WEB-INF/classes/org/example/legacy/OrderController.class", handler},
      {"WEB-INF/classes/org/example/legacy/AnnotatedController.class", annotated},
      {"WEB-INF/views/orders/list.jsp", "<html/>"},
      {"WEB-INF/legacy.jsp", "<html/>"},
      {"WEB-INF/tags/header.jspf", "<p/>"},
      {"index.html", "<html/>"},
      {"css/site.css", "body {}"},
      {"WEB-INF/lib/library.jar", "not read"},
      {"META-INF/context.xml", "<Context/>"}
    ])
  end

  test "finds the JSPs and static files of the web application" do
    c = analyze(war(web_files()))

    templates =
      for e <- c.elements, e.type == "template", do: {e.key, e.name, e.attributes["view_name"]}

    assert Enum.sort(templates) == [
             {"/WEB-INF/legacy.jsp", "legacy", "legacy"},
             {"/WEB-INF/tags/header.jspf", "/WEB-INF/tags/header.jspf", nil},
             {"/WEB-INF/views/orders/list.jsp", "orders/list", "orders/list"}
           ]

    resources = for e <- c.elements, e.type == "resource_file", do: e.key

    assert Enum.sort(resources) == [
             "/WEB-INF/applicationContext.xml",
             "/WEB-INF/dispatcher-servlet.xml",
             "/WEB-INF/views.xml",
             "/WEB-INF/web.xml",
             "/css/site.css",
             "/index.html",
             "application.properties",
             "services.xml"
           ]

    assert %{"path" => "css/site.css", "media_type" => "text/css"} =
             Enum.find(c.elements, &(&1.key == "/css/site.css")).attributes

    assert c.diagnostics == []
  end

  test "links controllers and URL handler beans to the JSPs they render" do
    c = analyze(war(web_files()))
    n = names(c)

    renders = for l <- c.links, l.type == "renders", do: {n[l.from], n[l.to]}

    assert Enum.sort(renders) == [
             {"org.example.legacy.AnnotatedController#legacy()Ljava/lang/String;",
              "/WEB-INF/legacy.jsp"},
             {"org.example.legacy.OrderController#handleRequestInternal(Ljavax/servlet/http/HttpServletRequest;Ljavax/servlet/http/HttpServletResponse;)Lorg/springframework/web/servlet/ModelAndView;",
              "/WEB-INF/views/orders/list.jsp"}
           ]
  end

  test "an EAR has no files of its own" do
    [artifact | rest] = elements()
    ear = %{artifact | attributes: Map.put(artifact.attributes, "layout", "ear")}

    c =
      analyze(war([{"META-INF/application.xml", "<application/>"}, {"app.war", "x"}]), [
        ear | rest
      ])

    assert for(e <- c.elements, e.type in ["template", "resource_file"], do: e) == []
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
