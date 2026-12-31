# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.AnnotationCodeTest do
  use ExUnit.Case, async: true

  alias SdmapSdk.Element
  alias SdmapSpring.{AnnotationCode, Aspects, Events, Java, Proxied}
  alias SdmapSpringConfig.Values

  @cache "org.springframework.cache.annotation."
  @jcache "javax.cache.annotation."
  @security "org.springframework.security."
  @prepost "org.springframework.security.access.prepost."
  @component "org.springframework.stereotype.Component"
  @string "java.lang.String"
  @object "java.lang.Object"

  defp annotation(type, values \\ %{}), do: %{"type" => type, "values" => values}

  defp class(name, attributes \\ %{}) do
    %Element{
      id: name,
      type: "unit",
      key: "a." <> name,
      name: name,
      source: "s",
      parent: "artifact",
      attributes:
        Map.merge(
          %{"kind" => "class", "access" => ["public"], "interfaces" => [], "annotations" => []},
          attributes
        )
    }
  end

  defp component(name, bean \\ nil, attributes \\ %{}) do
    values = if bean, do: %{"value" => bean}, else: %{}
    class(name, Map.merge(%{"annotations" => [annotation(@component, values)]}, attributes))
  end

  # A method, whose id is `Class#name` with the number of its parameters.
  defp method(class, name, parameters \\ [], returns \\ @string, attributes \\ %{}) do
    descriptor = "(#{Enum.map_join(parameters, &"L#{&1};")})L#{returns};"

    %Element{
      id: "#{class}##{name}/#{length(parameters)}",
      type: "function",
      key: "a.#{class}##{name}#{descriptor}",
      name: name,
      source: "s",
      parent: class,
      attributes:
        Map.merge(
          %{
            "kind" => "method",
            "access" => ["public"],
            "annotations" => [],
            "descriptor" => descriptor,
            "parameters" => parameters,
            "returns" => returns
          },
          attributes
        )
    }
  end

  # The service with one annotated method `Shop#get(order)`.
  defp shop(annotations, class_annotations \\ []) do
    [
      class("Shop", %{"annotations" => [annotation(@component) | class_annotations]}),
      method("Shop", "get", ["a.Order"], "a.Item", %{
        "annotations" => annotations,
        "parameter_names" => ["order"]
      }),
      method("Shop", "key"),
      class("Order"),
      method("Order", "key"),
      method("Order", "customer", [], "a.Customer"),
      class("Customer"),
      method("Customer", "key"),
      class("Item"),
      method("Item", "key"),
      component("Guard", "guard"),
      method("Guard", "ok", [@object])
    ]
  end

  defp world(elements, switches) do
    config =
      class("Config", %{
        "annotations" => [
          annotation("org.springframework.context.annotation.Configuration") | switches
        ]
      })

    artifact = %Element{id: "artifact", type: "artifact", key: "a", name: "a", source: "s"}
    java = Java.of(Java.base(List.flatten([artifact, config | elements])), artifact)
    {java, Java.classes(java)}
  end

  defp caching(values \\ %{}), do: [annotation(@cache <> "EnableCaching", values)]

  defp security,
    do: [
      annotation(@security <> "config.annotation.method.configuration.EnableMethodSecurity")
    ]

  # The links to the annotated method: `{from, phase, order, possible?}`,
  # and the calls that were not found.
  defp called(elements, switches) do
    {java, classes} = world(elements, switches)
    proxied = Proxied.find(java, classes)
    code = AnnotationCode.context(java, proxied, fn _ -> :error end)
    found = Aspects.analyze(java, classes, proxied, code, Values.read([]))

    {interceptors, called} =
      Enum.split_with(found.links, &(java.by_id[&1.from] == nil))

    missing =
      for %{code: :rule_bean_not_found, message: message} <- found.diagnostics,
          do: message |> String.split(~r/ calls |, but/) |> Enum.at(1)

    %{
      calls: called |> Enum.map(&call/1) |> Enum.sort(),
      missing: missing,
      proceeds: for(l <- interceptors, do: l.attributes["proceeds"])
    }
  end

  defp call(%{from: from, attributes: a}),
    do: {from, a["phase"], a["order"], a["heuristic"] == true}

  defp cacheable(values), do: [annotation(@cache <> "Cacheable", Map.put(values, "value", "c"))]
  defp by_key(text), do: called(shop(cacheable(%{"key" => text})), caching())

  @before 2_147_483_646

  describe "an expression" do
    test "calls a bean, the object, a parameter and what these give" do
      for {text, from} <- [
            {"@guard.ok(#order)", "Guard#ok/1"},
            {"#root.target.key()", "Shop#key/0"},
            {"target.key()", "Shop#key/0"},
            {"#order.key()", "Order#key/0"},
            {"#p0.key() + '-'", "Order#key/0"},
            {"#a0?.key()", "Order#key/0"},
            {"T(a.Order).key()", "Order#key/0"},
            {"new a.Order().key()", "Order#key/0"},
            {"#order.customer().key()", "Customer#key/0"},
            {"#order.customer.key()", "Customer#key/0"}
          ] do
        %{calls: calls, missing: []} = by_key(text)
        assert {from, "before", @before, false} in calls, text
      end
    end

    test "follows fields and getters, and stops where the map ends" do
      elements = [
        class("Order", %{
          "fields" => [
            %{"name" => "customer", "type" => "a.Customer", "access" => ["public"]},
            %{"name" => "note", "type" => @string, "access" => []}
          ]
        }),
        method("Order", "getItem", [], "a.Item")
      ]

      elements =
        shop(cacheable(%{"key" => "#order.customer.key() + #order.item.key()"})) ++ elements

      elements = Enum.reject(elements, &(&1.id == "Order#customer/0"))
      elements = elements |> Enum.reverse() |> Enum.uniq_by(& &1.id)

      assert %{calls: [{"Customer#key/0", _, _, _}, {"Item#key/0", _, _, _}], missing: []} =
               called(elements, caching())

      for text <- [
            "#order.note.trim()",
            "T(java.util.Objects).hash(1)",
            "#root.args.size()",
            "key("
          ],
          do: assert(%{calls: [], missing: []} = by_key(text))
    end

    test "names what is not found, and does not guess" do
      assert by_key("@none.ok(1)").missing == ["@none.ok"]
      assert by_key("@guard.ok()").missing == ["@guard.ok"]
      assert by_key("#ordr.key()").missing == ["#ordr.key"]
    end

    test "finds a parameter by the name that @P or @Param gives it" do
      named = annotation("org.springframework.data.repository.query.Param", %{"value" => "o"})

      elements =
        for e <- shop([annotation(@prepost <> "PreAuthorize", %{"value" => "#o.key() != null"})]) do
          if e.id == "Shop#get/1",
            do: put_in(e.attributes["parameter_annotations"], [[named]]),
            else: e
        end

      assert %{calls: [{"Order#key/0", "before", 201, false}], missing: []} =
               called(elements, security())
    end

    test "may call each implementation of an interface, or the declared method for many" do
      elements = fn count ->
        [
          shop(cacheable(%{"key" => "#order.key()"}))
          |> Enum.reject(&(&1.id in ["Order", "Order#key/0"])),
          class("Order", %{"kind" => "interface", "access" => ["public", "abstract"]}),
          method("Order", "key", [], @string, %{"access" => ["public", "abstract"]}),
          for(
            i <- 1..count,
            do: [class("O#{i}", %{"interfaces" => ["a.Order"]}), method("O#{i}", "key")]
          )
        ]
      end

      assert called(elements.(1), caching()).calls == [{"O1#key/0", "before", @before, false}]

      assert called(elements.(2), caching()).calls == [
               {"O1#key/0", "before", @before, true},
               {"O2#key/0", "before", @before, true}
             ]

      assert called(elements.(9), caching()).calls == [{"Order#key/0", "before", @before, true}]
    end
  end

  describe "caching" do
    test "@Cacheable may skip the method, its unless follows it, a condition guards the key" do
      values = %{
        "condition" => "@guard.ok(1)",
        "key" => "#order.key()",
        "unless" => "#result.key() == null"
      }

      assert called(shop(cacheable(values)), caching()) == %{
               calls: [
                 {"Guard#ok/1", "before", @before, false},
                 {"Item#key/0", "after_returning", nil, true},
                 {"Order#key/0", "before", @before, true}
               ],
               missing: [],
               proceeds: ["possible"]
             }
    end

    test "the order of the switch holds for what it calls" do
      elements = shop(cacheable(%{"key" => "#order.key()", "unless" => "#result.key() == null"}))

      assert called(elements, caching(%{"order" => 5})).calls == [
               {"Item#key/0", "after_returning", 5, false},
               {"Order#key/0", "before", 4, false}
             ]
    end

    test "@CachePut and @CacheEvict ask after the method, unless beforeInvocation" do
      call = fn type, values ->
        found = called(shop([annotation(@cache <> type, values)]), caching())
        {found.calls, found.proceeds}
      end

      values = %{"value" => "c", "key" => "#order.key()"}
      assert {[{_, "after_returning", nil, false}], [nil]} = call.("CachePut", values)
      assert {[{_, "after_returning", nil, false}], [nil]} = call.("CacheEvict", values)

      assert {[{_, "before", @before, false}], [nil]} =
               call.("CacheEvict", Map.put(values, "beforeInvocation", true))

      assert {[], [nil]} = call.("CacheEvict", Map.put(values, "allEntries", true))
    end

    test "a @CachePut without condition runs the method in any case" do
      proceeds = fn put ->
        put = annotation(@cache <> "CachePut", Map.put(put, "value", "c"))
        called(shop([put | cacheable(%{})]), caching()).proceeds
      end

      assert proceeds.(%{}) == [nil]
      assert proceeds.(%{"condition" => "true"}) == ["possible"]
    end

    test "a @CacheEvict beside a @Cacheable does not run the method in any case" do
      evict = annotation(@cache <> "CacheEvict", %{"value" => "c"})
      assert called(shop([evict]), caching()).proceeds == [nil]
      assert called(shop([evict | cacheable(%{})]), caching()).proceeds == ["possible"]
    end

    test "JSR-107's @CacheResult may skip the method" do
      assert called(shop([annotation(@jcache <> "CacheResult")]), caching()).proceeds == [
               "possible"
             ]
    end

    # Beans of the key generator and the cache resolver, and an application's
    # configuration that returns others.
    defp generators do
      [
        for {name, interface, method, arity} <- [
              {"Keys", "KeyGenerator", "generate", 3},
              {"OtherKeys", "KeyGenerator", "generate", 3},
              {"Caches", "CacheResolver", "resolveCaches", 1}
            ] do
          interfaces = ["org.springframework.cache.interceptor." <> interface]

          [
            component(name, Macro.underscore(name), %{"interfaces" => interfaces}),
            method(name, method, List.duplicate(@object, arity))
          ]
        end,
        component("Setup", nil, %{"interfaces" => [@cache <> "CachingConfigurer"]}),
        method(
          "Setup",
          "keyGenerator",
          [],
          "org.springframework.cache.interceptor.KeyGenerator",
          %{
            "control_flow" => %{
              "nodes" => [
                %{"kind" => "create", "class" => "a.OtherKeys"},
                %{"kind" => "return", "value" => %{"node" => 0}}
              ]
            }
          }
        )
      ]
    end

    test "asks the key generator and the cache resolver: named, of the class, or the default" do
      call = fn values, config ->
        [shop(cacheable(values), config), generators()] |> called(caching()) |> Map.get(:calls)
      end

      other = {"OtherKeys#generate/3", "before", @before, false}
      keys = {"Keys#generate/3", "before", @before, false}
      caches = {"Caches#resolveCaches/1", "before", @before, false}

      config = [
        annotation(@cache <> "CacheConfig", %{
          "keyGenerator" => "keys",
          "cacheResolver" => "caches"
        })
      ]

      assert call.(%{}, []) == [other]
      assert call.(%{"keyGenerator" => "keys", "cacheResolver" => "caches"}, []) == [caches, keys]
      assert call.(%{}, config) == [caches, keys]
      assert call.(%{"key" => "1", "cacheManager" => "m"}, config) == []
    end

    test "the default key generator may be a lambda" do
      lambda = "a.Setup#lambda$keyGenerator$0()L#{@string};"

      nodes = [
        %{"kind" => "call", "lambda" => true, "method" => lambda},
        %{"kind" => "return", "value" => %{"node" => 0}}
      ]

      elements = [
        component("Setup", nil, %{"interfaces" => [@cache <> "CachingConfigurer"]}),
        method("Setup", "keyGenerator", [], @object, %{"control_flow" => %{"nodes" => nodes}}),
        method("Setup", "lambda$keyGenerator$0")
      ]

      assert called([shop(cacheable(%{})), elements], caching()).calls == [
               {"Setup#lambda$keyGenerator$0/0", "before", @before, false}
             ]
    end

    test "a generator that is no bean is named" do
      assert called(shop(cacheable(%{"keyGenerator" => "nope"})), caching()).missing ==
               ["@nope.generate"]
    end
  end

  describe "security" do
    defp evaluator(name) do
      [
        component(name, nil, %{"interfaces" => [@security <> "access.PermissionEvaluator"]}),
        method(name, "hasPermission", List.duplicate(@object, 3)),
        method(name, "hasPermission", List.duplicate(@object, 4))
      ]
    end

    defp pre(text), do: annotation(@prepost <> "PreAuthorize", %{"value" => text})
    defp post(text), do: annotation(@prepost <> "PostAuthorize", %{"value" => text})

    test "hasPermission asks the application's evaluator" do
      rule = shop([pre("hasPermission(#order, 'read')"), post("hasPermission(1, 'x', 'read')")])

      assert called([rule, evaluator("Access")], security()).calls == [
               {"Access#hasPermission/3", "before", 201, false},
               {"Access#hasPermission/4", "after_returning", 501, false}
             ]

      assert [
               {"Access#hasPermission/3", _, _, true},
               {_, _, _, true},
               {_, _, _, true},
               {_, _, _, true}
             ] =
               called([rule, evaluator("Access"), evaluator("Second")], security()).calls

      assert called(rule, security()).calls == []
    end

    test "calls what the result and the object give" do
      rule = shop([post("returnObject.key() == this.key()")])

      assert called(rule, security()).calls == [
               {"Item#key/0", "after_returning", 501, false},
               {"Shop#key/0", "after_returning", 501, false}
             ]
    end

    test "the handler of a denied call may answer in place of the method" do
      handler =
        annotation(@security <> "authorization.method.HandleAuthorizationDenied", %{
          "handlerClass" => %{"class" => "a.Denied"}
        })

      denied = [
        component("Denied"),
        method("Denied", "handleDeniedInvocation", [@object, @object])
      ]

      result = method("Denied", "handleDeniedInvocationResult", [@object, @object])

      for {method, class} <- [{[handler], []}, {[], [handler]}] do
        assert called([shop([pre("@guard.ok(1)") | method], class), denied], security()) == %{
                 calls: [
                   {"Denied#handleDeniedInvocation/2", "before", 201, true},
                   {"Guard#ok/1", "before", 199, false}
                 ],
                 missing: [],
                 proceeds: ["possible"]
               }
      end

      after_it = shop([post("false"), handler])

      assert %{
               calls: [{"Denied#handleDeniedInvocation/2", "after_returning", 501, true}],
               proceeds: [nil]
             } = called([after_it, denied], security())

      assert %{calls: [{"Denied#handleDeniedInvocationResult/2", _, _, true}]} =
               called([after_it, denied, result], security())
    end
  end

  @retry "org.springframework.retry.annotation."
  @state "java.lang.IllegalStateException"

  defp retry(type, values \\ %{}), do: [annotation(@retry <> type, values)]

  defp retries,
    do: [
      annotation(@retry <> "EnableRetry"),
      annotation("org.springframework.resilience.annotation.EnableResilientMethods")
    ]

  defp retry_mark, do: %{"annotations" => retry("Retryable")}

  # A `@Recover` method of the service.
  defp recover(name, parameters, returns \\ "a.Item"),
    do: method("Shop", name, parameters, returns, %{"annotations" => retry("Recover")})

  describe "a retry" do
    defp recovered(values \\ %{}, methods) do
      found = called([shop(retry("Retryable", values)), methods], retries())
      for {"Shop#" <> name, "after_throwing", nil, several?} <- found.calls, do: {name, several?}
    end

    test "ends in a @Recover method that fits the method" do
      assert recovered([recover("rec", [@state, "a.Order"])]) == [{"rec/2", false}]
      assert recovered([recover("any", [])]) == [{"any/0", false}]
      assert recovered([recover("text", [@state], @string)]) == []
      assert recovered([recover("other", [@state, "a.Customer"])]) == []
      assert recovered([recover("more", [@state, "a.Order", "a.Order"])]) == []
    end

    test "ends in none for a checked exception that the method does not declare" do
      assert recovered([recover("io", ["java.io.IOException"])]) == []
      assert recovered([recover("all", ["java.lang.Exception"])]) == [{"all/1", false}]
      # What a library's exception is, the map does not tell.
      assert recovered([recover("lib", ["org.lib.Broken", "a.Order"])]) == [{"lib/2", false}]

      broken = class("Broken", %{"super" => "java.lang.Exception"})
      assert recovered([broken, recover("own", ["a.Broken", "a.Order"])]) == []
    end

    test "reads a class with @Recover methods once, and no other" do
      retried = for i <- 1..5, do: method("Shop", "m#{i}", [], "a.Item", retry_mark())
      io = recover("io", ["java.io.IOException"])
      {java, classes} = world([shop(retry("Retryable")), retried, io, class("Other")], retries())
      proxied = Proxied.find(java, classes)

      read = fn class ->
        send(self(), {:read, class.id})
        {:ok, "no class file"}
      end

      code = AnnotationCode.context(java, proxied, read)
      Aspects.analyze(java, classes, proxied, code, Values.read([]))
      assert {:messages, [{:read, "Shop"}]} = Process.info(self(), :messages)
    end

    test "may end in each of several, or in the one that it names" do
      methods = [recover("one", [@state]), recover("two", ["java.lang.Throwable"])]
      assert recovered(methods) == [{"one/1", true}, {"two/1", true}]
      assert recovered(%{"recover" => "two"}, methods) == [{"two/1", false}]
    end

    test "prefers the return type of the method to one below it" do
      below = class("Special", %{"super" => "a.Item"})
      special = recover("special", [@state], "a.Special")
      assert recovered([below, special]) == [{"special/1", false}]
      assert recovered([below, special, recover("item", [@state])]) == [{"item/1", false}]
    end

    defp listener(name) do
      [
        component(name, Macro.underscore(name), %{
          "interfaces" => ["org.springframework.retry.RetryListener"]
        }),
        for(
          {m, arity} <- [{"open", 2}, {"onError", 3}, {"close", 3}],
          do: method(name, m, List.duplicate(@object, arity))
        )
      ]
    end

    test "tells its listeners: those it names, else all" do
      calls = fn values ->
        [shop(retry("Retryable", values)), listener("Log"), listener("Count")]
        |> called(retries())
      end

      log = [
        {"Log#close/3", "after", @before, false},
        {"Log#onError/3", "after_throwing", nil, false},
        {"Log#open/2", "before", @before, false}
      ]

      assert calls.(%{"listeners" => ["log"]}) == %{calls: log, missing: [], proceeds: [nil]}
      assert calls.(%{"listeners" => [""]}).calls == []
      assert length(calls.(%{}).calls) == 6
      assert "@none.open" in calls.(%{"listeners" => ["none"]}).missing
    end

    test "asks the beans in its expressions" do
      values = %{
        "exceptionExpression" => "@guard.ok(#root)",
        "maxAttemptsExpression" => "\#{@limits.max()}",
        "backoff" => annotation(@retry <> "Backoff", %{"delayExpression" => "@limits.delay()"})
      }

      limits = [component("Limits", "limits"), method("Limits", "max"), method("Limits", "delay")]

      assert called([shop(retry("Retryable", values)), limits], retries()) == %{
               calls: [
                 {"Guard#ok/1", "after_throwing", nil, false},
                 {"Limits#delay/0", "before", @before, true},
                 {"Limits#max/0", "before", @before, true}
               ],
               missing: [],
               proceeds: [nil]
             }
    end

    test "with @CircuitBreaker may skip the method" do
      elements = [shop(retry("CircuitBreaker")), recover("rec", [@state])]

      assert called(elements, retries()) == %{
               calls: [{"Shop#rec/1", "after_throwing", nil, false}],
               missing: [],
               proceeds: ["possible"]
             }
    end

    test "of Spring 7 asks its predicate" do
      type = "org.springframework.resilience.annotation.Retryable"
      annotations = [annotation(type, %{"predicate" => %{"class" => "a.Again"}})]
      again = [class("Again"), method("Again", "shouldRetry", [@object, @object])]

      assert called([shop(annotations), again], retries()).calls == [
               {"Again#shouldRetry/2", "after_throwing", nil, false}
             ]
    end
  end

  describe "@Async" do
    @scheduling "org.springframework.scheduling."
    @pool "org.springframework.scheduling.concurrent.ThreadPoolTaskExecutor"

    # The calls for a method without a result, run on the named executor.
    defp async(elements, executor \\ nil, returns \\ "void") do
      values = if executor, do: %{"value" => executor}, else: %{}

      shop =
        for e <- shop([annotation(@scheduling <> "annotation.Async", values)]) do
          if e.id == "Shop#get/1", do: put_in(e.attributes["returns"], returns), else: e
        end

      found = called([shop, elements], [annotation(@scheduling <> "annotation.EnableAsync")])
      {found.calls, found.missing}
    end

    defp lambda(key), do: %{"kind" => "call", "lambda" => true, "method" => key}

    # A pool of Spring with a decorator, a lambda, made by `Pools#name()`.
    defp pool(name, attributes \\ %{}) do
      code = method("Pools", "decorate$#{name}", [@object], @object)

      nodes = [
        %{"kind" => "create", "class" => @pool},
        lambda(code.key),
        %{
          "kind" => "call",
          "method" => @pool <> "#setTaskDecorator(L;)V",
          "on" => %{"node" => 0},
          "from" => [%{"node" => 1}]
        },
        %{"kind" => "return", "value" => %{"node" => 0}}
      ]

      executor = "java.util.concurrent.Executor"
      attributes = Map.merge(%{"control_flow" => %{"nodes" => nodes}}, attributes)
      [method("Pools", name, [], executor, attributes), code]
    end

    defp bean_pool(name) do
      bean = annotation("org.springframework.context.annotation.Bean")
      pool(name, %{"annotations" => [bean]})
    end

    defp own_executor(name) do
      [
        component(name, Macro.underscore(name), %{
          "interfaces" => ["org.springframework.core.task.TaskExecutor"]
        }),
        method(name, "execute", [@object])
      ]
    end

    test "passes the executor that it names, and its decorator" do
      own = {"Mine#execute/1", "before", @before, false}
      decorated = {"Pools#decorate$fast/1", "before", @before, false}
      elements = [own_executor("Mine"), component("Pools"), bean_pool("fast"), bean_pool("slow")]

      assert async(elements, "mine") == {[own], []}
      assert async(elements, "fast") == {[decorated], []}
      # Such as Spring Boot's own.
      assert async(elements, "applicationTaskExecutor") == {[], []}
    end

    test "without a name passes the only executor, or one of several" do
      own = own_executor("Mine")
      pools = [component("Pools"), bean_pool("fast")]
      assert {[{"Mine#execute/1", _, _, false}], []} = async(own)
      assert {[{"Pools#decorate$fast/1", _, _, false}], []} = async(pools)

      assert {[{"Mine#execute/1", _, _, true}, {"Pools#decorate$fast/1", _, _, true}], []} =
               async([own, pools])

      default = [component("Pools"), bean_pool("fast"), bean_pool("taskExecutor")]
      assert {[{"Pools#decorate$taskExecutor/1", _, _, false}], []} = async(default)

      decorator =
        component("Mark", nil, %{"interfaces" => ["org.springframework.core.task.TaskDecorator"]})

      assert {[{"Mark#decorate/1", _, _, false}], []} =
               async([decorator, method("Mark", "decorate", [@object], @object)])
    end

    # What runs around the task `work$0` that a method hands to a call on the field `pool`,
    # into which Spring puts the beans `injected`.
    defp around(pools, call, on, from, injected) do
      nodes = [
        lambda("a.Shop#work$0()V"),
        %{"kind" => "call", "method" => call, "on" => on, "from" => from}
      ]

      fields = [%{"name" => "pool", "injected" => injected}]
      task = %{method("Shop", "work$0") | key: "a.Shop#work$0()V"}
      go = method("Shop", "go", [], "void", %{"control_flow" => %{"nodes" => nodes}})
      {java, classes} = world([class("Shop", %{"fields" => fields}), go, task, pools], [])
      java = Map.put(java, :callers, %{})
      code = AnnotationCode.context(java, Proxied.find(java, classes), fn _ -> :error end)
      code |> AnnotationCode.around_tasks(classes) |> Enum.map(&{&1.to, call(&1)}) |> Enum.sort()
    end

    test "is not needed for the decorator of an executor that the code hands a task" do
      pools = [component("Pools"), bean_pool("fast"), bean_pool("slow")]
      [fast, slow] = for name <- ~w(fast slow), do: hd(bean_pool(name)).key
      field = %{"field" => "pool", "of" => %{"this" => true}}
      task = %{"node" => 0}
      execute = @pool <> "#execute(Ljava/lang/Runnable;)V"

      async =
        "java.util.concurrent.CompletableFuture#runAsync(Ljava/lang/Runnable;" <>
          "Ljava/util/concurrent/Executor;)Ljava/util/concurrent/CompletableFuture;"

      sure = [{"Shop#work$0/0", {"Pools#decorate$fast/1", "before", nil, false}}]
      assert around(pools, execute, field, [task], [fast]) == sure
      assert around(pools, async, nil, [task, field], [fast]) == sure

      assert [
               {_, {"Pools#decorate$fast/1", _, _, true}},
               {_, {"Pools#decorate$slow/1", _, _, true}}
             ] =
               around(pools, execute, field, [task], [fast, slow])

      assert around(pools, @pool <> "#initialize()V", field, [], [fast]) == []
      assert around(pools, execute, %{field | "field" => "other"}, [task], [fast]) == []
    end

    test "runs the code that a decorator gives back around the task" do
      runnable = "java.lang.Runnable"
      code = "a.Pools#code(L;Ljava/lang/Runnable;)V"
      run = %{"kind" => "call", "method" => runnable <> "#run()V", "on" => %{"parameter" => 1}}

      give = fn extra ->
        nodes = [
          %{
            "kind" => "call",
            "lambda" => true,
            "method" => code,
            "from" => [%{"this" => true}, %{"parameter" => 1}, %{"parameter" => 0}]
          },
          %{"kind" => "return", "value" => %{"node" => 0}}
        ]

        [bean, decorate] = bean_pool("fast")
        parameters = [@object, runnable]
        flow = %{"nodes" => nodes ++ extra, "edges" => [%{"from" => 0, "to" => 1}]}
        decorate = put_in(decorate.attributes["control_flow"], flow)

        [
          component("Pools"),
          bean,
          put_in(decorate.attributes["parameters"], parameters),
          %{
            method("Pools", "code", [@object, runnable], "void", %{
              "control_flow" => %{
                "nodes" => [%{"kind" => "initial"}, run, %{"kind" => "return"}],
                "edges" => [%{"from" => 0, "to" => 1}, %{"from" => 1, "to" => 2}]
              }
            })
            | key: code
          }
        ]
      end

      assert {[{"Pools#code/2", "around", @before, false}], []} = async(give.([]), "fast")
    end

    test "takes what the AsyncConfigurer returns; its handler hears of a method without a result" do
      handler = method("Pools", "handle", List.duplicate(@object, 3), "void")
      nodes = [lambda(handler.key), %{"kind" => "return", "value" => %{"node" => 0}}]

      elements = [
        component("Pools", nil, %{
          "interfaces" => [@scheduling <> "annotation.AsyncConfigurer"]
        }),
        pool("getAsyncExecutor"),
        method("Pools", "getAsyncUncaughtExceptionHandler", [], @object, %{
          "control_flow" => %{"nodes" => nodes}
        }),
        handler,
        own_executor("Mine")
      ]

      decorated = {"Pools#decorate$getAsyncExecutor/1", "before", @before, false}

      assert async(elements) ==
               {[decorated, {"Pools#handle/3", "after_throwing", nil, false}], []}

      assert async(elements, nil, "java.util.concurrent.Future") == {[decorated], []}
    end
  end

  test "the condition of an event listener runs before it, and may keep it from running" do
    {java, classes} = world(shop([]), [])
    code = AnnotationCode.context(java, Proxied.find(java, classes), fn _ -> :error end)
    listener = &%{method: java.by_id["Shop#get/1"], condition: &1}

    for {text, from} <- [
          {"@guard.ok(#order)", "Guard#ok/1"},
          {"#event.key() != null", "Order#key/0"},
          {"#root.event.key() != null", "Order#key/0"},
          {"event.key() != null", "Order#key/0"}
        ] do
      assert {[link], []} = Events.asked(code, listener.(text))
      assert {link.from, link.to} == {from, "Shop#get/1"}

      assert link.attributes == %{
               "phase" => "before",
               "mechanism" => "pipeline",
               "binding" => "annotation",
               "stage" => "dispatch",
               "proceeds" => "possible"
             }
    end

    assert {[], [%{message: message}]} = Events.asked(code, listener.("@none.ok()"))
    assert message =~ "@none.ok"
  end

  test "the order of the elements does not change the links" do
    elements =
      List.flatten([
        shop(cacheable(%{"unless" => "#result.key() == @guard.ok(1)"})),
        generators(),
        evaluator("Access")
      ])

    expected = called(elements, caching())
    for _ <- 1..5, do: assert(called(Enum.shuffle(elements), caching()) == expected)
  end
end
