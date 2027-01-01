# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.DomainEventsTest do
  use ExUnit.Case, async: true

  alias SdmapSdk.Element
  alias SdmapSpring.{Events, Java}

  @p "io.sdmap.domain."
  @root "org.springframework.data.domain.AbstractAggregateRoot"
  @crud "org.springframework.data.repository.CrudRepository"
  @domain_events %{"type" => "org.springframework.data.domain.DomainEvents", "values" => %{}}
  @object "(Ljava/lang/Object;)"

  defp class(name, attributes \\ %{}) do
    defaults = %{"kind" => "class", "access" => [], "annotations" => [], "interfaces" => []}
    Element.new("unit", "app", @p <> name, attributes: Map.merge(defaults, attributes))
  end

  defp method(owner, signature, attributes \\ %{}) do
    defaults = %{"kind" => "method", "access" => [], "annotations" => []}

    Element.new("function", "app", owner.key <> "#" <> signature,
      parent: owner.id,
      attributes: Map.merge(defaults, attributes)
    )
  end

  # A method that creates an event of each of `events` and hands it to
  # `register`, a method of `owner`.
  defp registering(owner, signature, register, events) do
    nodes =
      Enum.flat_map(Enum.with_index(events), fn {event, i} ->
        [
          %{"kind" => "create", "class" => @p <> event},
          %{"kind" => "call", "method" => register, "from" => [%{"node" => 2 * i}]}
        ]
      end)

    method(owner, signature, %{"control_flow" => %{"nodes" => nodes}})
  end

  # The repository of an aggregate, with the methods a `CrudRepository` has.
  defp repository(name, aggregate) do
    type =
      class(name, %{
        "kind" => "interface",
        "access" => ["abstract"],
        "interfaces" => [@crud],
        "generic_interfaces" => ["#{@crud}<#{aggregate.key}, java.lang.Long>"]
      })

    signatures = [
      "save#{@object}Ljava/lang/Object;",
      "saveAll(Ljava/lang/Iterable;)Ljava/lang/Iterable;",
      "delete#{@object}V",
      "deleteAll(Ljava/lang/Iterable;)V",
      "deleteAll()V",
      "deleteById#{@object}V",
      "findById#{@object}Ljava/util/Optional;"
    ]

    [type | Enum.map(signatures, &method(type, &1))]
  end

  # The publishers as {method, event class, below}, without the package.
  defp publishers(elements, calls \\ []) do
    artifact = Element.new("artifact", "app", "app")
    java = Java.of(Java.base([artifact | elements]), artifact)
    by_key = Map.new(elements, &{&1.key, &1.id})
    callers = Map.new(calls, fn {from, to} -> {by_key[@p <> to], [by_key[@p <> from]]} end)

    {found, []} =
      Events.publishers(java, Java.classes(java), fn _ -> {:error, :none} end, callers)

    for p <- found, p.heuristic do
      assert p.line == nil
      {String.replace(p.method.key, @p, ""), String.replace(p.event, @p, ""), p.below}
    end
  end

  # The events that a method of a repository surely publishes, if it is called so.
  defp surely(elements, callers) do
    artifact = Element.new("artifact", "app", "app")
    java = Java.of(Java.base([artifact | elements]), artifact)
    save = Enum.find(elements, &(&1.key =~ "#save("))
    callers = %{save.id => Enum.map(callers, & &1.id)}

    {found, []} =
      Events.publishers(java, Java.classes(java), fn _ -> {:error, :none} end, callers)

    for %{heuristic: false, method: ^save} = p <- found, do: String.replace(p.event, @p, "")
  end

  # A flow through all nodes; with `:maybe`, a way leads past the node 2.
  defp run(owner, signature, nodes, maybe \\ nil) do
    nodes = [%{"kind" => "initial"} | nodes] ++ [%{"kind" => "final"}]
    edges = for i <- 1..(length(nodes) - 1), do: %{"from" => i - 1, "to" => i}
    past = if maybe, do: [%{"from" => 1, "to" => 3}], else: []
    method(owner, signature, %{"control_flow" => %{"nodes" => nodes, "edges" => past ++ edges}})
  end

  test "saving surely publishes what every caller has registered before" do
    order = class("Order", %{"super" => @root})
    register = "#{order.key}#registerEvent#{@object}Ljava/lang/Object;"
    [_, save | _] = orders = repository("Orders", order)
    service = class("Service")
    new = &%{"kind" => "create", "class" => @p <> &1}
    call = &%{"kind" => "call", "method" => &1, "from" => &2}

    registers = [new.("Paid"), call.(register, [%{"node" => 1}])]
    pay = run(order, "pay()V", registers)
    paid = %{"kind" => "call", "method" => pay.key, "on" => %{"node" => 1}}
    saves = call.(save.key, [%{"node" => 1}])

    one = run(service, "one()V", [new.("Order"), paid, saves])
    two = run(service, "two()V", [new.("Order"), saves])
    elements = [order, pay, service, one, two | orders]

    assert surely(elements, [one]) == ["Paid"]
    assert surely(elements, [one, two]) == []
    assert surely(elements, []) == []
    # `if (…) registerEvent(…)`
    maybe = run(order, "pay()V", registers, :maybe)
    assert surely([order, maybe, service, one | orders], [one]) == []
  end

  defp by_method(publishers),
    do:
      Enum.group_by(publishers, &elem(&1, 0), &elem(&1, 1))
      |> Map.new(fn {m, e} -> {m, Enum.sort(e)} end)

  test "saving or deleting an aggregate publishes the events it registers" do
    order = class("Order", %{"super" => @root, "generic_super" => "#{@root}<#{@p}Order>"})
    register = "#{order.key}#registerEvent#{@object}Ljava/lang/Object;"
    and_event = "#{order.key}#andEvent#{@object}L#{String.replace(@root, ".", "/")};"

    elements =
      [
        order,
        registering(order, "place()V", register, ["Placed"]),
        registering(order, "close()V", and_event, ["Closed", "Archived"])
      ] ++ repository("Orders", order)

    assert by_method(publishers(elements)) ==
             Map.new(
               [
                 "save#{@object}Ljava/lang/Object;",
                 "saveAll(Ljava/lang/Iterable;)Ljava/lang/Iterable;"
               ] ++
                 ["delete#{@object}V", "deleteAll(Ljava/lang/Iterable;)V"],
               &{"Orders#" <> &1, ~w(Archived Closed Placed)}
             )

    assert Enum.all?(publishers(elements), &(elem(&1, 2) == false))
  end

  test "the events of the class above count, and an event that a caller hands in" do
    base = class("Base", %{"access" => ["abstract"], "super" => @root})
    order = class("Order", %{"super" => base.key})
    service = class("Service")
    register = "#{base.key}#registerEvent#{@object}Ljava/lang/Object;"

    # `Base.raise(Object)` registers its parameter, `Service.run()` passes a new event.
    raising =
      method(base, "raise#{@object}V", %{
        "control_flow" => %{
          "nodes" => [%{"kind" => "call", "method" => register, "from" => [%{"parameter" => 0}]}]
        }
      })

    elements =
      [
        base,
        raising,
        registering(base, "touch()V", register, ["Touched"]),
        order,
        service,
        registering(service, "run()V", raising.key, ["Shipped"])
      ] ++ repository("Orders", order)

    found = publishers(elements, [{"Service#run()V", "Base#raise#{@object}V"}])
    assert by_method(found)["Orders#save#{@object}Ljava/lang/Object;"] == ~w(Shipped Touched)
  end

  test "a method with @DomainEvents publishes its return or element type and what is below it" do
    invoice = class("Invoice")

    events = fn returns, generic ->
      method(invoice, "events()L#{String.replace(returns, ".", "/")};", %{
        "annotations" => [@domain_events],
        "generic_returns" => generic
      })
    end

    published = fn returns, generic ->
      [invoice, events.(returns, generic) | repository("Invoices", invoice)]
      |> publishers()
      |> Enum.filter(&(elem(&1, 0) == "Invoices#save#{@object}Ljava/lang/Object;"))
    end

    save = "Invoices#save#{@object}Ljava/lang/Object;"
    collection = "java.util.Collection"

    assert published.(collection, "#{collection}<#{@p}InvoiceEvent>") == [
             {save, "InvoiceEvent", true}
           ]

    assert published.(@p <> "InvoiceEvent", nil) == [{save, "InvoiceEvent", true}]
    assert published.(collection, "#{collection}<java.lang.Object>") == []
    assert published.(collection, nil) == []

    # `Collection<Object> events() { return List.of(new Paid()); }`
    of = %{"kind" => "call", "method" => "java.util.List#of(L;)L;", "from" => [%{"node" => 0}]}
    nodes = [%{"kind" => "create", "class" => @p <> "Paid"}, of]
    nodes = nodes ++ [%{"kind" => "return", "value" => %{"node" => 1}}]
    made = events.(collection, "#{collection}<java.lang.Object>")
    made = put_in(made.attributes["control_flow"], %{"nodes" => nodes})
    assert surely([invoice, made | repository("Invoices", invoice)], []) == ["Paid"]
  end

  test "a class that is no aggregate with domain events publishes nothing" do
    plain = class("Plain")
    register = "#{plain.key}#registerEvent#{@object}V"

    elements =
      [plain, registering(plain, "place()V", register, ["Placed"])] ++ repository("Plains", plain)

    assert publishers(elements) == []

    # Nor does an aggregate without a repository in the map.
    order = class("Order", %{"super" => @root})
    assert publishers([order, registering(order, "place()V", register, ["Placed"])]) == []
  end

  test "does not depend on the order of the elements" do
    order = class("Order", %{"super" => @root})
    register = "#{order.key}#registerEvent#{@object}Ljava/lang/Object;"

    elements =
      [order, registering(order, "place()V", register, ["Placed", "Paid"])] ++
        repository("Orders", order)

    assert publishers(Enum.shuffle(elements)) == publishers(elements)
    assert publishers(Enum.reverse(elements)) == publishers(elements)
  end
end
