# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.WebAspectsTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  import SdmapSpring.TestHelper

  alias SdmapSdk.{Element, Link}
  alias SdmapSpec.CanonicalJson
  alias SdmapSpring.Analyzer

  @golden Path.expand("golden/web-aspects-app.jsonl", __DIR__)
  @w "io.sdmap.web."
  @do_filter "#doFilter(Ljakarta/servlet/ServletRequest;Ljakarta/servlet/ServletResponse;" <>
               "Ljakarta/servlet/FilterChain;)V"
  @request "Ljakarta/servlet/http/HttpServletRequest;Ljakarta/servlet/http/HttpServletResponse;"
  @endpoints [
    "GET /api/orders/{id}",
    "POST /api/orders",
    "GET /api/returns",
    "GET /api/returns/last",
    "GET /api/returns/old",
    "GET /api/returns/count",
    "GET /api/stock",
    "GET /api/stock/new",
    "GET /admin/health",
    "POST /admin/purge"
  ]
  @all @endpoints ++
         for(p <- ~w(user account tenant current zone none), do: "GET /arguments/#{p}")

  defp analyze(elements \\ web_aspects_app_elements()) do
    {:ok, c} = Analyzer.analyze(web_aspects_app(elements))
    names = Map.new(elements ++ c.elements, &{&1.id, label(&1)})
    {c, names}
  end

  # The intercepts links from a method, by the label of their target,
  # without the attributes `mechanism` (always `pipeline`) and `stage`
  # (tested on its own).
  defp from(c, n, method) do
    for l <- c.links, l.type == "intercepts", n[l.from] == method, into: %{} do
      assert l.attributes["mechanism"] == "pipeline"
      {n[l.to], Map.drop(l.attributes, ~w(mechanism stage))}
    end
  end

  # The stages of the intercepts links from methods of a class.
  defp stages(c, n, class) do
    for l <- c.links,
        l.type == "intercepts",
        String.starts_with?(n[l.from] || "", class <> "#"),
        uniq: true,
        do: l.attributes["stage"]
  end

  defp each(endpoints, attributes), do: Map.new(endpoints, &{&1, attributes})

  test "filters run at the transport stage, interceptors at dispatch, advice at handling" do
    {c, n} = analyze()

    for {stage, package, classes} <- [
          {"transport", "filters.", ~w(ApiKeyFilter AuditFilter RequestLogFilter)},
          {"dispatch", "interceptors.", ~w(AdminInterceptor TimingInterceptor)},
          {"handling", "advice.", ~w(ApiErrors Envelope GlobalErrors)}
        ],
        class <- classes do
      assert stages(c, n, @w <> package <> class) == [stage], class
    end
  end

  test "a filter bean without registration runs round every endpoint" do
    {c, n} = analyze()

    assert from(c, n, @w <> "filters.RequestLogFilter" <> @do_filter) ==
             each(@all, %{
               "phase" => "around",
               "binding" => "global",
               "side" => "in",
               "order" => 1
             })
  end

  test "a FilterRegistrationBean maps its filter to its URL patterns, with its order" do
    {c, n} = analyze()

    method =
      @w <> "filters.ApiKeyFilter#doFilterInternal(#{@request}Ljakarta/servlet/FilterChain;)V"

    # shouldNotFilter may skip requests: heuristic.
    assert from(c, n, method) ==
             each(Enum.drop(@endpoints, -2), %{
               "phase" => "around",
               "binding" => "pattern",
               "pattern" => "/api/*",
               "side" => "in",
               "order" => 10,
               "heuristic" => true
             })

    # A disabled registration: the filter runs nowhere.
    assert from(c, n, @w <> "filters.LegacyFilter" <> @do_filter) == %{}
  end

  test "@WebFilter with @ServletComponentScan maps its URL patterns" do
    {c, n} = analyze()

    assert from(c, n, @w <> "filters.AuditFilter" <> @do_filter) ==
             each(Enum.take(@endpoints, -2), %{
               "phase" => "around",
               "binding" => "pattern",
               "pattern" => "/admin/*",
               "side" => "in"
             })
  end

  test "handler interceptors run where their path patterns say, by their own methods" do
    {c, n} = analyze()
    interceptor = @w <> "interceptors."

    global = %{"binding" => "global", "side" => "in"}

    assert from(
             c,
             n,
             interceptor <> "TimingInterceptor#preHandle(#{@request}Ljava/lang/Object;)Z"
           ) ==
             each(@all, Map.put(global, "phase", "before"))

    assert from(
             c,
             n,
             interceptor <>
               "TimingInterceptor#postHandle(#{@request}Ljava/lang/Object;" <>
               "Lorg/springframework/web/servlet/ModelAndView;)V"
           ) == each(@all, Map.put(global, "phase", "after_returning"))

    # /admin/** without the excluded /admin/health.
    admin = %{"binding" => "pattern", "pattern" => "/admin/**", "side" => "in", "order" => 1}

    assert from(c, n, interceptor <> "AdminInterceptor#preHandle(#{@request}Ljava/lang/Object;)Z") ==
             %{"POST /admin/purge" => Map.put(admin, "phase", "before")}

    assert from(
             c,
             n,
             interceptor <>
               "AdminInterceptor#afterCompletion(#{@request}Ljava/lang/Object;Ljava/lang/Exception;)V"
           ) == %{"POST /admin/purge" => Map.put(admin, "phase", "after")}
  end

  test "exception handlers of controller advice handle the controllers in scope" do
    {c, n} = analyze()
    orders = @w <> "api.OrderController"
    returns = @w <> "api.ReturnsController"
    admin = @w <> "admin.AdminController"

    assert from(
             c,
             n,
             @w <>
               "advice.ApiErrors#badRequest(Ljava/lang/IllegalArgumentException;)Ljava/lang/String;"
           ) ==
             each([orders, returns], %{
               "phase" => "after_throwing",
               "binding" => "pattern",
               "pattern" => "io.sdmap.web.api",
               "error_handling" => %{
                 "exceptions" => ["java.lang.IllegalArgumentException"],
                 "status" => "BAD_REQUEST"
               }
             })

    # Without classes in the annotation: the parameter's exception.
    assert from(
             c,
             n,
             @w <>
               "advice.ApiErrors#notFound(Ljava/util/NoSuchElementException;)Ljava/lang/String;"
           )[
             orders
           ]["error_handling"] == %{
             "exceptions" => ["java.util.NoSuchElementException"],
             "status" => "NOT_FOUND"
           }

    fallback = %{
      "phase" => "after_throwing",
      "binding" => "global",
      "error_handling" => %{"exceptions" => ["java.lang.Exception"]}
    }

    assert from(
             c,
             n,
             @w <> "advice.GlobalErrors#fallback(Ljava/lang/Exception;)Ljava/lang/String;"
           ) ==
             %{
               orders => fallback,
               returns => fallback,
               admin => fallback,
               (@w <> "arguments.ArgumentController") => fallback,
               (@w <> "callbacks.StockController") => fallback
             }

    # A controller's own handler.
    assert from(c, n, orders <> "#conflict(Ljava/lang/IllegalStateException;)Ljava/lang/String;") ==
             %{
               orders => %{
                 "phase" => "after_throwing",
                 "binding" => "annotation",
                 "error_handling" => %{
                   "exceptions" => ["java.lang.IllegalStateException"],
                   "status" => "CONFLICT"
                 }
               }
             }
  end

  test "a method that always throws the same exception names the handler that Spring takes" do
    returns = @w <> "api.ReturnsController"
    argument = "java.lang.IllegalArgumentException"

    handled = fn elements ->
      {c, n} = analyze(elements)
      for %{attributes: %{"errors" => e}} = m <- c.enrichments, into: %{}, do: {n[m.element], e}
    end

    gone = "#{returns}#gone(Ljava/lang/IllegalStateException;)Ljava/lang/String;"
    old = "#{returns}#old()Ljava/lang/String;"
    all = web_aspects_app_elements()
    # The resolver before the handlers may handle the exception itself.
    assert handled.(all) == %{}
    elements = Enum.reject(all, &(&1.key == @w <> "callbacks.FirstResolver"))

    # Not `count()`: two advice classes without an order handle its exception.
    assert handled.(elements) == %{old => %{"handled_by" => gone}}

    ordered = fn class, order ->
      fn elements ->
        order = %{
          "type" => "org.springframework.core.annotation.Order",
          "values" => %{"value" => order}
        }

        for e <- elements do
          if e.key == @w <> class,
            do: %{e | attributes: Map.update!(e.attributes, "annotations", &[order | &1])},
            else: e
        end
      end
    end

    count = "#{returns}#count()Ljava/lang/String;"

    bad =
      @w <>
        "advice.ApiErrors#badRequest(L#{String.replace(argument, ".", "/")};)Ljava/lang/String;"

    any = @w <> "advice.GlobalErrors#fallback(Ljava/lang/Exception;)Ljava/lang/String;"

    # The first advice with a handler, not the nearest class of all.
    assert handled.(ordered.("advice.ApiErrors", 1).(elements))[count] == %{"handled_by" => bad}

    assert handled.(ordered.("advice.GlobalErrors", 1).(elements))[count] == %{
             "handled_by" => any
           }

    # To read a parameter may fail before the method runs.
    given =
      for e <- elements,
          do:
            if(e.key == old,
              do: %{e | attributes: Map.put(e.attributes, "parameters", ["long"])},
              else: e
            )

    assert handled.(given) == %{}
  end

  test "a body advice runs after its controllers return, as a heuristic" do
    {c, n} = analyze()

    assert from(
             c,
             n,
             @w <>
               "advice.Envelope#beforeBodyWrite(Ljava/lang/Object;Lorg/springframework/core/MethodParameter;" <>
               "Ljava/lang/Object;Ljava/lang/Object;)Ljava/lang/Object;"
           ) == %{
             (@w <> "api.OrderController") => %{
               "phase" => "after_returning",
               "binding" => "registration",
               "heuristic" => true,
               "order" => -1
             }
           }
  end

  test "a WebFilter warns in a servlet application" do
    {c, n} = analyze()

    assert for(d <- c.diagnostics, d.code == :aspect_not_enabled, do: n[d.location["element"]]) ==
             [@w <> "reactive.TraceWebFilter"]
  end

  test "in a reactive application, WebFilters run round every endpoint and servlet code nowhere" do
    elements =
      Enum.map(web_aspects_app_elements(), fn
        %Element{type: "library"} = e ->
          %{e | attributes: Map.put(e.attributes, "artifact", "spring-webflux")}

        e ->
          e
      end)

    {c, n} = analyze(elements)

    assert from(
             c,
             n,
             @w <>
               "reactive.TraceWebFilter#filter(Lorg/springframework/web/server/ServerWebExchange;" <>
               "Lorg/springframework/web/server/WebFilterChain;)Lreactor/core/publisher/Mono;"
           ) == each(@all, %{"phase" => "around", "binding" => "global", "side" => "in"})

    # The getters run where the application writes JSON, whatever serves it.
    assert for(
             l <- c.links,
             l.type == "intercepts",
             code = n[l.from],
             not (code =~ "callbacks.S"),
             uniq: true,
             do: code
           )
           |> length() == 1

    assert c.diagnostics |> Enum.filter(&(&1.code == :aspect_not_enabled)) == []
  end

  describe "before a handler method" do
    @a @w <> "arguments."
    @controller @a <> "ArgumentController"

    # The handler methods that a method of a class runs before, with
    # whether it only may run.
    defp before({c, n}, class, method) do
      for l <- c.links,
          l.type == "intercepts",
          String.starts_with?(n[l.from], "#{@a}#{class}##{method}("),
          into: %{} do
        assert %{"phase" => "before", "stage" => "handling"} = l.attributes
        place = n[l.to] |> String.replace_prefix(@controller, "") |> String.replace(~r/\(.*/, "")
        {place, l.attributes["heuristic"] == true}
      end
    end

    test "the resolvers that support its parameters run, up to the first that does for sure" do
      resolved = &before(analyze(), &1, "resolveArgument")

      # The first, not the one for its super class or any type.
      assert resolved.("UserResolver") == %{"#user" => false}
      assert resolved.("AccountResolver") == %{"#account" => false}

      assert resolved.("PageResolver") == %{"#account" => false}

      # Asks for two things, so the one after it may run, too.
      assert resolved.("TenantResolver") == %{"#tenant" => true, "#current" => true}
      assert resolved.("CurrentResolver") == %{"#tenant" => true, "#current" => true}

      # `!=` tells nothing: any parameter that no other resolver takes for sure.
      assert resolved.("OtherResolver") == %{
               (@w <> "api.OrderController#find") => true,
               (@w <> "api.OrderController#place") => true
             }
    end

    test "resolvers of a configuration with a condition may run" do
      profile = %{
        "type" => "org.springframework.context.annotation.Profile",
        "values" => %{"value" => ["test"]}
      }

      elements =
        for e <- web_aspects_app_elements() do
          if e.key == @a <> "ArgumentConfig",
            do: %{e | attributes: Map.update!(e.attributes, "annotations", &[profile | &1])},
            else: e
        end

      assert %{"#user" => true} = before(analyze(elements), "UserResolver", "resolveArgument")
    end

    test "the only converter for the type of a value that the request must have runs" do
      assert before(analyze(), "ZoneConverter", "convert") == %{"#zone" => false}

      # A second one for the same type.
      elements = web_aspects_app_elements()
      zone = Enum.find(elements, &(&1.key == @a <> "ZoneConverter"))
      convert = Enum.find(elements, &String.starts_with?(&1.key, zone.key <> "#convert("))
      other = %{zone | id: "other", key: @a <> "OtherConverter"}

      two = [
        other,
        %{
          convert
          | id: "m",
            key: String.replace(convert.key, zone.key, other.key),
            parent: "other"
        }
      ]

      assert before(analyze(elements ++ two), "ZoneConverter", "convert") == %{"#zone" => true}
    end

    test "methods for the model run before each, those for a binder where there is something to bind" do
      analyzed = analyze()
      assert before(analyzed, "ArgumentController", "defaults") == %{"" => false}

      assert before(analyzed, "ArgumentController", "binder") ==
               Map.new(~w(user account tenant current zone), &{"##{&1}", true})
    end
  end

  describe "the order of what runs next to a handler method" do
    # The orders at a handler method and its controller, by class and method.
    defp orders({c, n}, handler) do
      for l <- c.links,
          l.type == "intercepts" and l.attributes["stage"] == "handling",
          n[l.to] == @controller or String.starts_with?(n[l.to], "#{@controller}##{handler}("),
          l.attributes["phase"] != "after_throwing",
          into: %{} do
        [name | _] = n[l.from] |> String.split(".") |> List.last() |> String.split("(")
        {name, l.attributes["order"]}
      end
    end

    defp changed(key, attributes) do
      for e <- web_aspects_app_elements() do
        if String.starts_with?(e.key, "#{@controller}##{key}("),
          do: %{e | attributes: Map.merge(e.attributes, attributes)},
          else: e
      end
    end

    # A controller advice with the order that runs before and after a body is
    # read, and with what the handler method returned.
    defp body_advice(name, order) do
      annotated = &for {type, values} <- &1, do: %{"type" => type, "values" => values}
      mvc = "org.springframework.web.servlet.mvc.method.annotation."
      class = Enum.find(web_aspects_app_elements(), &(&1.key == @controller))

      advice = %{
        class
        | id: name,
          key: "x." <> name,
          name: name,
          attributes: %{
            "kind" => "class",
            "interfaces" => [mvc <> "RequestBodyAdvice", mvc <> "ResponseBodyAdvice"],
            "annotations" =>
              annotated.([
                {"org.springframework.web.bind.annotation.ControllerAdvice", %{}}
                | if(order,
                    do: [{"org.springframework.core.annotation.Order", %{"value" => order}}],
                    else: []
                  )
              ])
          }
      }

      methods =
        for {method, annotations} <- [
              {"beforeBodyRead", []},
              {"afterBodyRead", []},
              {"beforeBodyWrite", []},
              {"model", [{"org.springframework.web.bind.annotation.ModelAttribute", %{}}]},
              {"binder", [{"org.springframework.web.bind.annotation.InitBinder", %{}}]}
            ] do
          %{
            advice
            | id: "#{name}##{method}",
              type: "function",
              key: "x.#{name}##{method}()V",
              name: method <> "()",
              parent: name,
              attributes: %{"annotations" => annotated.(annotations)}
          }
        end

      [advice | methods]
    end

    test "resolvers run in the order of the parameters" do
      assert %{"AccountResolver#resolveArgument" => 1, "PageResolver#resolveArgument" => 3} =
               orders(analyze(), "account")

      swapped = changed("account", %{"parameters" => [@a <> "Page", @a <> "Account"]})

      assert %{"AccountResolver#resolveArgument" => 3, "PageResolver#resolveArgument" => 1} =
               orders(analyze(swapped), "account")
    end

    test "for one parameter, a binder runs before the converter" do
      assert %{"ArgumentController#binder" => 1, "ZoneConverter#convert" => 2} =
               orders(analyze(), "zone")
    end

    test "advice runs by its order, then the controller; what returns, the other way round" do
      body = %{"type" => "org.springframework.web.bind.annotation.RequestBody", "values" => %{}}

      analyzed =
        "none"
        |> changed(%{"parameters" => ["java.lang.String"], "parameter_annotations" => [[body]]})
        |> Enum.concat(body_advice("Late", nil) ++ body_advice("Early", 5))
        |> analyze()

      assert orders(analyzed, "none") == %{
               "Early#model" => -3,
               "Late#model" => -2,
               "ArgumentController#defaults" => -1,
               "Early#beforeBodyRead" => 1,
               "Late#beforeBodyRead" => 2,
               "Early#afterBodyRead" => 3,
               "Late#afterBodyRead" => 4,
               "Early#binder" => 5,
               "Late#binder" => 6,
               "ArgumentController#binder" => 7,
               "Early#beforeBodyWrite" => -1,
               "Late#beforeBodyWrite" => -2
             }

      # Without a body, no advice for one runs.
      refute is_map_key(orders(analyzed, "user"), "Early#beforeBodyRead")
    end
  end

  describe "what the container and Spring MVC call back" do
    @c @w <> "callbacks."

    test "listeners run round every endpoint; not every request makes a session" do
      {c, n} = analyze()
      round = %{"binding" => "global", "side" => "in"}
      log = &from(c, n, @c <> "RequestLog##{&1}(Ljakarta/servlet/ServletRequestEvent;)V")
      outside = Map.put(round, "order", -2_147_483_649)

      assert log.("requestInitialized") == each(@all, Map.put(outside, "phase", "before"))
      assert log.("requestDestroyed") == each(@all, Map.put(outside, "phase", "after"))

      session = Map.merge(round, %{"phase" => "before", "heuristic" => true})
      created = "SessionLog#sessionCreated(Ljakarta/servlet/http/HttpSessionEvent;)V"
      assert from(c, n, @c <> created) == each(@all, session)
    end

    test "a filter may be a lambda, as a bean or in its registration" do
      {c, n} = analyze()

      lambda =
        &(@c <> "CallbackConfig#lambda$" <> &1 <> String.trim_leading(@do_filter, "#doFilter"))

      round = %{"phase" => "around", "side" => "in"}

      assert from(c, n, lambda.("stamping$0")) == each(@all, Map.put(round, "binding", "global"))

      assert from(c, n, lambda.("counting$1")) ==
               each(
                 ["GET /api/stock", "GET /api/stock/new"],
                 Map.merge(round, %{"binding" => "pattern", "pattern" => "/api/stock/*"})
               )
    end

    test "a resolver before those of Spring MVC gets every exception of a controller" do
      {c, n} = analyze()
      key = "FirstResolver#resolveException(#{@request}Ljava/lang/Object;Ljava/lang/Exception;)"
      found = from(c, n, @c <> key <> "Lorg/springframework/web/servlet/ModelAndView;")
      assert map_size(found) == 5

      assert found[@w <> "api.OrderController"] == %{
               "phase" => "after_throwing",
               "binding" => "global",
               "order" => -1,
               "error_handling" => %{"exceptions" => ["java.lang.Exception"]}
             }
    end

    test "the getters with an effect run when the result is written as JSON" do
      {c, n} = analyze()
      stock = "StockController#"
      written = &(from(c, n, @c <> &1) |> Map.new(fn {to, a} -> {to, a["heuristic"] == true} end))
      new = @c <> stock <> "create()Lio/sdmap/web/callbacks/Stock;"
      all = @c <> stock <> "all(Lio/sdmap/web/callbacks/Level;)Ljava/util/List;"

      # Sure for the object that the method creates; a list may be empty.
      assert written.("Stock#isCounted()Z") == %{new => false, all => true}
      # What another getter returns may be null.
      assert written.("Shelf#isFull()Z") == %{new => true, all => true}
      # One is ignored, one only gives a field.
      assert written.("Stock#isHidden()Z") == %{}
      assert written.("Stock#getName()Ljava/lang/String;") == %{}
    end

    test "getters are followed up to five objects inside each other" do
      elements = web_aspects_app_elements()
      find = fn start -> Enum.find(elements, &String.starts_with?(&1.key, @c <> start)) end
      {shelf, full, get} = {find.("Shelf"), find.("Shelf#isFull"), find.("Stock#getShelf")}
      name = &if(&1 == 0, do: shelf.key, else: "#{shelf.key}#{&1}")

      # Each shelf gives the next one.
      chain = fn n ->
        for i <- 0..n,
            e <- [shelf, full, get],
            not (i == 0 and e != get),
            not (i == n and e == get) do
          key = "#{name.(i)}#{e.key |> String.split("#") |> tl() |> Enum.map(&("#" <> &1))}"
          returned = if e == get, do: %{"returns" => name.(i + 1)}, else: %{}
          parent = if e == shelf, do: shelf.parent, else: if(i == 0, do: shelf.id, else: "u#{i}")
          id = if e == shelf, do: "u#{i}", else: "#{e.id}#{i}"
          %{e | key: key, id: id, parent: parent, attributes: Map.merge(e.attributes, returned)}
        end
      end

      cut = fn n ->
        {c, _} = analyze(elements ++ chain.(n))
        for(d <- c.diagnostics, d.code == :limit_exceeded, do: d.message) |> length()
      end

      assert cut.(3) == 0
      # `create()` and `all()`.
      assert cut.(4) == 2
    end

    test "a formatter that only the configuration adds reads a parameter" do
      {c, n} = analyze()
      parse = "LevelFormatter#parse(Ljava/lang/String;Ljava/util/Locale;)L"
      found = from(c, n, @c <> parse <> "io/sdmap/web/callbacks/Level;")
      assert [%{"phase" => "before", "binding" => "registration"} = a] = Map.values(found)
      refute a["heuristic"]
    end
  end

  test "matches the golden file" do
    {c, _n} = analyze()
    actual = canonical(c)
    if System.get_env("SDMAP_UPDATE_GOLDEN") == "1", do: File.write!(@golden, actual)

    assert actual == File.read!(@golden),
           "golden file differs; run with SDMAP_UPDATE_GOLDEN=1 to update it and review the diff"
  end

  property "the order of the elements does not change the result" do
    elements = web_aspects_app_elements()
    expected = canonical(elem(analyze(elements), 0))

    check all(
            shuffled <- StreamData.constant(elements) |> StreamData.map(&Enum.shuffle/1),
            max_runs: 10
          ) do
      assert canonical(elem(analyze(shuffled), 0)) == expected
    end
  end

  defp canonical(c) do
    links =
      c.links
      |> Enum.filter(&(&1.type == "intercepts"))
      |> Enum.sort_by(&Link.sort_key/1)
      |> Enum.map(&Link.to_json/1)

    diagnostics =
      for d <- c.diagnostics,
          d.code in [:aspect_not_enabled, :unresolved_interceptor, :unresolved_pattern],
          do: %{
            "code" => Atom.to_string(d.code),
            "message" => d.message,
            "location" => d.location
          }

    (links ++ diagnostics) |> Enum.map_join(&(CanonicalJson.encode!(&1) <> "\n"))
  end
end
