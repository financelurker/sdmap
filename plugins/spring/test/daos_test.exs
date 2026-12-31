# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

defmodule SdmapSpring.DaosTest do
  # Counts the calls of the functions of modules, in every process.
  use ExUnit.Case, async: false

  alias SdmapJavaFlow.Injection
  alias SdmapSdk.{Element, Link}
  alias SdmapSpring.{Daos, Java}

  @entities %{"Order" => ["orders"], "Tag" => ["tags"]}
  @crud "org.springframework.data.repository.CrudRepository"
  @save {@crud, "save", "(LObject;)LObject;"}
  @simple "org.springframework.data.jpa.repository.support.SimpleJpaRepository"
  @dao %{"type_parameters" => ["T"], "access" => ["abstract"]}

  defp class(key, attributes) do
    base = %{"kind" => "class", "interfaces" => [], "access" => []}
    element("unit", key, "artifact", Map.merge(base, Map.new(attributes)))
  end

  defp extends(key, super, more \\ []) do
    [raw | _] = String.split(super, "<")
    class(key, [{"super", raw}, {"generic_super", super} | more])
  end

  # A method whose control flow makes `calls` one after the other: `{:open,
  # type}` for an access of an entity that the class does not know, or
  # `{key, attributes}` of the node.
  defp method(key, calls \\ [], attributes \\ %{}) do
    nodes =
      for call <- calls do
        case call do
          {:open, _type} -> %{"kind" => "call"}
          {:node, node} -> node
          {key, more} -> Map.merge(%{"kind" => "call", "method" => key, "dispatch" => true}, more)
        end
      end

    nodes = [%{"kind" => "initial"} | nodes] ++ [%{"kind" => "return"}, %{"kind" => "final"}]
    edges = for i <- 1..(length(nodes) - 1), do: %{"from" => i - 1, "to" => i}

    flow = %{"nodes" => nodes, "edges" => edges, "regions" => [], "truncated" => false}
    [owner, _] = String.split(key, "#")
    element("function", key, owner, Map.merge(%{"control_flow" => flow}, attributes))
  end

  defp element(type, key, parent, attributes) do
    %Element{
      id: key,
      type: type,
      key: key,
      name: key,
      source: "s",
      parent: parent,
      attributes: attributes
    }
  end

  @this %{"on" => %{"this" => true}}
  @super %{"on" => %{"this" => true}, "dispatch" => false}
  defp on(field), do: %{"on" => %{"field" => field, "of" => %{"this" => true}}}

  defp injects(class, field, beans),
    do:
      Link.new("injects", class, hd(beans), %{"points" => [%{"field" => field, "beans" => beans}]})

  # `{caller, type, table, sure?}` of each access found; `open` are the
  # accesses that a class leaves open, `{method, type, node}`.
  defp access(elements, open, injects \\ []) do
    for {m, type, table, attrs, _made} <- made(elements, open, injects),
        do: {m, type, table, attrs["runs"] != "possible"}
  end

  defp made(elements, open, injects, entity_of \\ fn _type -> "T" end) do
    artifact = element("artifact", "artifact", nil, %{})
    java = Java.of(Java.base([artifact | elements]), artifact)
    methods = for e <- elements, e.type == "function", into: %{}, do: {e.key, e}

    calls =
      for {_key, m} <- Enum.sort(methods) do
        called =
          for %{"method" => key} <- m.attributes["control_flow"]["nodes"], uniq: true do
            [owner, name, rest] = String.split(key, ["#", "("], parts: 3)
            {owner, name, "(" <> rest}
          end

        {m, called}
      end

    classes = for e <- elements, e.type == "unit", do: e
    open = for {key, type, at} <- open, do: {methods[key], type, at, @save}

    for {type, m, table, attrs, made} <-
          java
          |> Daos.index(classes, open, calls, Injection.in_fields(java, injects))
          |> Daos.access(java, @entities, entity_of, open, calls),
        do: {m.key, type, table, attrs, made}
  end

  # Dao<T> with save(T) and OrderDao extends Dao<Order>, called by Use on
  # its field `dao`, of the type and with the beans given.
  defp world(classes, type \\ "OrderDao", beans \\ ["OrderDao"]) do
    elements = [
      class("Dao", @dao),
      method("Dao#save(LObject;)V", [{:open, "writes"}]),
      class("Use", %{}),
      method("Use#go()V", [{type <> "#save(LObject;)V", on("dao")}])
      | classes
    ]

    access(
      elements,
      [{"Dao#save(LObject;)V", "writes", 1}],
      if(beans, do: [injects("Use", "dao", beans)], else: [])
    )
  end

  defp order_dao, do: extends("OrderDao", "Dao<Order>")

  test "the caller writes the entity of the class of the object" do
    assert world([order_dao()]) == [{"Use#go()V", "writes", "orders", true}]
  end

  test "a method that overrides the generic one replaces it" do
    none = [order_dao(), method("OrderDao#save(LObject;)V")]
    assert world(none) == []

    # With `super.save(e)`, it has the access itself.
    itself = [order_dao(), method("OrderDao#save(LObject;)V", [{"Dao#save(LObject;)V", @super}])]
    assert world(itself) == [{"OrderDao#save(LObject;)V", "writes", "orders", true}]
  end

  test "a bridge method stands for what it calls" do
    bridge =
      method("OrderDao#save(LObject;)V", [{"OrderDao#save(LOrder;)V", @this}], %{
        "access" => ["bridge", "synthetic"]
      })

    assert world([order_dao(), bridge, method("OrderDao#save(LOrder;)V")]) == []

    # Where javac adds it for an interface, it calls the generic method.
    [port, on_port] = [
      class("Port", %{"kind" => "interface", "access" => ["abstract"]}),
      extends("PortDao", "Dao<Order>", [{"interfaces", ["Port"]}])
    ]

    bridge =
      method("PortDao#save(LOrder;)V", [{"Dao#save(LObject;)V", @super}], %{
        "access" => ["bridge", "synthetic"]
      })

    caller = [class("Go", %{}), method("Go#go()V", [{"Port#save(LOrder;)V", on("port")}])]

    assert access(
             [class("Dao", @dao), method("Dao#save(LObject;)V", [{:open, "writes"}])] ++
               [port, on_port, bridge | caller],
             [{"Dao#save(LObject;)V", "writes", 1}],
             [injects("Go", "port", ["PortDao"])]
           ) == [{"Go#go()V", "writes", "orders", true}]
  end

  test "an access on some ways of the generic method is possible" do
    elements = fn flow ->
      generic = method("Dao#save(LObject;)V", [{:open, "writes"}])
      generic = update_in(generic.attributes["control_flow"], &Map.merge(&1, flow))

      [
        class("Dao", @dao),
        generic,
        order_dao(),
        class("Use", %{}),
        method("Use#go()V", [{"OrderDao#save(LObject;)V", on("dao")}])
      ]
    end

    open = [{"Dao#save(LObject;)V", "writes", 1}]
    injects = [injects("Use", "dao", ["OrderDao"])]
    ask = &(elements.(&1) |> access(open, injects) |> Enum.map(fn found -> elem(found, 3) end))

    assert ask.(%{}) == [true]

    round = for {a, b} <- [{0, 1}, {0, 2}, {1, 2}, {2, 3}], do: %{"from" => a, "to" => b}
    assert ask.(%{"edges" => round}) == [false]
    assert ask.(%{"regions" => [%{"nodes" => [1], "handler" => 2}]}) == [false]
    assert ask.(%{"truncated" => true}) == [false]
  end

  test "a call of the object's own method runs the one of its class" do
    update = [
      method("Dao#update(LObject;)V", [{"Dao#save(LObject;)V", @this}]),
      extends("QuietDao", "Dao<Tag>"),
      method("QuietDao#save(LObject;)V"),
      method("Use#update()V", [{"OrderDao#update(LObject;)V", on("dao")}]),
      method("Use#quiet()V", [{"QuietDao#update(LObject;)V", on("quiet")}])
    ]

    assert {"Use#update()V", "writes", "orders", true} in world([order_dao() | update])
    refute Enum.any?(world([order_dao() | update]), &(elem(&1, 0) == "Use#quiet()V"))
  end

  test "an access is sure only if each object that may be there makes it" do
    port = class("Port", %{"kind" => "interface"})
    saves = extends("Saves", "Dao<Order>", [{"interfaces", ["Port"]}])
    other = [class("Other", %{"interfaces" => ["Port"]}), method("Other#save(LObject;)V")]
    ask = fn classes, beans -> world([port, saves | classes], "Port", beans) end

    assert ask.(other, ["Saves"]) == [{"Use#go()V", "writes", "orders", true}]
    assert ask.(other, ["Other", "Saves"]) == [{"Use#go()V", "writes", "orders", false}]

    # Without beans, an object behind an interface may be one that the map
    # does not know, one of a class only that class or one below it.
    assert ask.([], nil) == [{"Use#go()V", "writes", "orders", false}]
    assert world([order_dao()], "OrderDao", nil) == [{"Use#go()V", "writes", "orders", true}]

    below = [extends("Below", "OrderDao"), method("Below#save(LObject;)V")]
    assert [{_, _, _, false}] = world([order_dao() | below], "OrderDao", nil)

    many = for i <- 1..60, do: extends("Below#{i}", "OrderDao")
    assert [{_, _, _, false}] = world([order_dao() | many], "OrderDao", nil)
  end

  test "where the map lacks the method of a bean, the type of the field tells" do
    port = class("Port", %{"kind" => "interface"})
    saves = extends("Saves", "Dao<Order>", [{"interfaces", ["Port"]}])
    ask = fn classes, beans -> world([port, saves | classes], "Port", beans) end
    possible = [{"Use#go()V", "writes", "orders", false}]

    # Below a class of a library, and none that the map knows at all.
    library = extends("Foreign", "lib.Base", [{"interfaces", ["Port"]}])
    assert ask.([library], ["Foreign"]) == possible
    assert ask.([library], ["Foreign", "Saves"]) == possible
    assert ask.([], ["lib.Port"]) == possible

    # A bean that implements the interface through a class above it.
    below = [class("Via", %{"interfaces" => ["Port"], "super" => "lib.Base"})]
    tags = extends("Tags", "Dao<Tag>")

    assert ask.([tags | below], ["Tags", "Via"]) |> Enum.map(&elem(&1, 2)) |> Enum.sort() ==
             ["orders", "tags"]
  end

  test "an object that the code creates has the class it creates" do
    created = [
      extends("Below", "OrderDao"),
      method("Below#save(LObject;)V"),
      method("Use#made()V", [
        {:node, %{"kind" => "create", "class" => "OrderDao"}},
        {"OrderDao#save(LObject;)V", %{"on" => %{"node" => 1}}}
      ])
    ]

    assert {"Use#made()V", "writes", "orders", true} in world([order_dao() | created])
  end

  # Dao<T> saves with its field `repo`, of a repository; `beans` are in that
  # of OrderDao.
  defp through_field(classes, beans) do
    save = Map.put(on("repo"), "kind", "call")

    elements =
      [
        class("Dao", @dao),
        method("Dao#save(LObject;)V", [{:node, save}]),
        order_dao(),
        class("Use", %{}),
        method("Use#go()V", [{"OrderDao#save(LObject;)V", on("dao")}]),
        class("Orders", %{"kind" => "interface", "interfaces" => [@crud]})
      ] ++ classes

    injects = if beans, do: [injects("OrderDao", "repo", beans)], else: []
    open = [{"Dao#save(LObject;)V", "writes", 1}]
    access(elements, open, [injects("Use", "dao", ["OrderDao"]) | injects])
  end

  test "a repository with code of its own for the call does not do what Spring Data does" do
    sure = [{"Use#go()V", "writes", "orders", true}]
    possible = [{"Use#go()V", "writes", "orders", false}]
    cached = class("Cached", %{"super" => @simple})
    own = method("Cached#save(LObject;)LObject;")
    inherited = %{own | attributes: Map.put(own.attributes, "inherited", [@simple])}

    assert through_field([], ["Orders"]) == sure
    assert through_field([cached, inherited], ["Cached"]) == sure
    assert through_field([cached, own], ["Cached"]) == []
    assert through_field([cached, own], ["Orders"]) == sure
    assert through_field([cached, own], ["Cached", "Orders"]) == possible

    # Where the map does not know the repository, it may be that one.
    assert through_field([], nil) == sure
    assert through_field([cached, own], nil) == possible

    # A method of the same name in a class that is no repository.
    other = [class("Other", %{}), method("Other#save(LObject;)LObject;")]
    assert through_field(other, nil) == sure
  end

  test "what a repository calls on `super` is for the entity that its class names" do
    elements = [
      extends("Cached", @simple <> "<Order>"),
      method("Cached#save(LObject;)LObject;", [
        {:node, Map.merge(@this, %{"kind" => "call", "from" => [%{"parameter" => 0}]})}
      ])
    ]

    # The type argument of the class above, as `Data` reads it.
    entity_of = fn type -> type |> String.split(["<", ">"]) |> Enum.at(1) end
    open = [{"Cached#save(LObject;)LObject;", "writes", 1}]

    assert [{"Cached#save(LObject;)LObject;", "writes", "orders", attrs, made}] =
             made(elements, open, [], entity_of)

    refute attrs["runs"]
    assert %{entity: "Order", given: %{"parameter" => 0}, returned?: true} = made

    # On another object, or without an entity that has a table.
    assert made(elements, open, [], fn _type -> "Unknown" end) == []
  end

  test "a class that names the entity in the type of a field says itself what it does" do
    field = %{"name" => "orders", "type" => @crud, "generic_type" => @crud <> "<Order>"}
    go = {:node, Map.merge(on("orders"), %{"kind" => "call", "from" => [%{"parameter" => 0}]})}
    entity_of = fn type -> type |> String.split(["<", ">"]) |> Enum.at(1) end

    ask = fn classes, beans ->
      elements = [class("Use", %{"fields" => [field]}), method("Use#go()V", [go]) | classes]

      for {m, type, table, attrs, made} <-
            made(elements, [{"Use#go()V", "writes", 1}], beans, entity_of),
          do: {m, type, table, attrs["runs"], made.given}
    end

    cached = [class("Cached", %{"super" => @simple}), method("Cached#save(LObject;)LObject;")]
    given = %{"parameter" => 0}
    assert ask.([], []) == [{"Use#go()V", "writes", "orders", nil, given}]
    assert ask.(cached, []) == [{"Use#go()V", "writes", "orders", "possible", given}]
    assert ask.(cached, [injects("Use", "orders", ["Cached"])]) == []
  end

  test "a call on a field takes the entity of that field" do
    fields =
      for {name, entity} <- [{"orders", "Order"}, {"tags", "Tag"}],
          do: %{"name" => name, "type" => "Plain", "generic_type" => "Plain<#{entity}>"}

    elements = [
      class("Plain", %{"type_parameters" => ["T"]}),
      method("Plain#save(LObject;)V", [{:open, "writes"}]),
      class("Two", %{"fields" => fields}),
      method("Two#tag()V", [{"Plain#save(LObject;)V", on("tags")}]),
      method("Two#given()V", [{"Plain#save(LObject;)V", %{"on" => %{"parameter" => 0}}}])
    ]

    assert access(elements, [{"Plain#save(LObject;)V", "writes", 1}]) == [
             {"Two#given()V", "writes", "orders", false},
             {"Two#given()V", "writes", "tags", false},
             {"Two#tag()V", "writes", "tags", true}
           ]
  end

  describe "the object that the caller gives" do
    @order %{"parameter" => 0}
    @saves %{"from" => [@order]}

    # What `go(order)` gives, which calls the generic `save(e)` with `nodes`.
    defp given(nodes, type) do
      at = Enum.find_index(nodes, &match?({:node, %{"method" => "Repo#save()V"}}, &1)) + 1

      elements = [
        class("HasStatus", %{"kind" => "interface", "access" => ["abstract"]}),
        class("Port", %{"kind" => "interface", "access" => ["abstract"]}),
        class("Dao", Map.put(@dao, "interfaces", ["Port"])),
        method("Dao#save(LHasStatus;)V", nodes),
        order_dao(),
        class("Use", %{}),
        method("Use#go(LOrder;)V", [{type <> "#save(LHasStatus;)V", Map.merge(on("dao"), @saves)}])
      ]

      found =
        made(elements, [{"Dao#save(LHasStatus;)V", "writes", at}], [
          injects("Use", "dao", ["OrderDao"])
        ])

      assert [{"Use#go(LOrder;)V", "writes", "orders", _, %{given: given}}] = found
      given
    end

    @repo {:node, %{"kind" => "call", "method" => "Repo#save()V", "from" => [@order]}}
    defp sets(on), do: {:node, %{"kind" => "call", "method" => "HasStatus#set(I)V", "on" => on}}

    test "is known if the generic method saves it as it is" do
      for type <- ["OrderDao", "Port"], do: assert(given([@repo], type) == @order)
    end

    test "is not known if the generic method may change it before or after" do
      keeps = {:node, %{"kind" => "write", "field" => "last", "value" => @order}}
      last = sets(%{"field" => "last", "of" => %{"this" => true}})

      for type <- ["OrderDao", "Port"],
          nodes <- [
            [sets(@order), @repo],
            [@repo, sets(@order)],
            [@repo, sets(%{"node" => 1})],
            [keeps, last, @repo],
            [keeps, @repo, last]
          ],
          do: assert(given(nodes, type) == nil)
    end
  end

  test "the calls grow linearly with the accesses in one method" do
    calls = fn n ->
      # Each saves the object of another parameter, which nothing changes, or
      # the first one, which the last node changes.
      saves =
        for i <- 0..(n - 1),
            do:
              {:node,
               %{
                 "kind" => "call",
                 "method" => "Repo#save()V",
                 "from" => [%{"parameter" => rem(i, 2) * i}]
               }}

      elements = [
        class("Dao", @dao),
        method("Dao#save()V", saves ++ [sets(@order)]),
        order_dao(),
        class("Use", %{}),
        method("Use#go()V", [{"OrderDao#save()V", on("dao")}])
      ]

      open = for i <- 1..n, do: {"Dao#save()V", "writes", i}

      SdmapTest.CallCount.total(
        [Daos, SdmapReach.EveryWay, SdmapJavaFlow.Unchanged, SdmapJavaFlow.CallPlaces],
        fn -> assert [_ | _] = access(elements, open, [injects("Use", "dao", ["OrderDao"])]) end
      )
    end

    assert calls.(400) / calls.(200) < 2.2
  end

  test "the work grows with the application" do
    # Each entity with its service below a generic one and a caller.
    calls = fn n ->
      elements =
        [
          class("Dao", @dao),
          method("Dao#save(LObject;)V", [{:open, "writes"}]),
          method("Dao#update(LObject;)V", [{"Dao#save(LObject;)V", @this}])
        ] ++
          for i <- 1..n,
              e <- [
                extends("Dao#{i}", "Dao<Order>"),
                class("Use#{i}", %{}),
                method("Use#{i}#go()V", [
                  {"Dao#{i}#update(LObject;)V", on("dao")},
                  {"Dao#save(LObject;)V", on("any")}
                ])
              ],
              do: e

      injects = for i <- 1..n, do: injects("Use#{i}", "dao", ["Dao#{i}"])

      SdmapTest.CallCount.total([Daos, SdmapReach.EveryWay, SdmapJavaFlow.Classes], fn ->
        assert length(access(elements, [{"Dao#save(LObject;)V", "writes", 1}], injects)) == n
      end)
    end

    assert calls.(200) / calls.(100) < 2.5
  end
end
