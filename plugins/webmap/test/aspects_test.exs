# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapWebmap.Activity.AspectsTest do
  use ExUnit.Case, async: true
  import SdmapWebmap.Facts, only: [places: 1]

  alias SdmapSdk.{Aspect, Element, Link}
  alias SdmapUml.Interceptors
  alias SdmapWebmap.Activity.Aspects

  # An artifact with a class Service (methods run and helper) in a
  # package, an operation that run exposes, a framework interceptor for
  # transactions and a filter of the application.
  setup do
    artifact = Element.new("artifact", "app", "app", name: "app")
    package = Element.new("namespace", "app", "com.shop", name: "com.shop", parent: artifact.id)
    class = Element.new("unit", "app", "com.shop.Service", name: "Service", parent: package.id)

    run =
      Element.new("function", "app", "com.shop.Service#run()V", name: "run()", parent: class.id)

    helper =
      Element.new("function", "app", "com.shop.Service#helper()V",
        name: "helper()",
        parent: class.id
      )

    filter_class =
      Element.new("unit", "app", "com.shop.Filter", name: "Filter", parent: package.id)

    filter =
      Element.new("function", "app", "com.shop.Filter#doFilter()V",
        name: "doFilter()",
        parent: filter_class.id
      )

    operation = Element.new("operation", "app", "GET /run", name: "GET /run", parent: artifact.id)

    framework =
      Aspect.framework_interceptors(
        artifact,
        [
          %{framework: "spring", concern: "transaction", name: "Transactions", mechanism: "proxy"}
        ],
        %{}
      )

    elements = [
      artifact,
      package,
      class,
      run,
      helper,
      filter_class,
      filter,
      operation | framework
    ]

    by_id = Map.new(elements, &{&1.id, &1})

    %{
      by_id: by_id,
      class: class,
      run: run,
      helper: helper,
      filter: filter,
      operation: operation,
      tx: Aspect.id(artifact, "spring", "transaction"),
      exposes: Link.new("exposes", run.id, operation.id)
    }
  end

  # What stands at a place, in short: `:place`, a step as its label with where
  # it runs, what goes round as its label with what runs inside; and the text.
  defp brief({{items, also}, runs}), do: {brief({items, also}), runs}
  defp brief({items, also}), do: {Enum.map(items, &item/1), also}

  defp item(:place), do: :place
  defp item({:round, %{label: label}, inner}), do: {label, Enum.map(inner, &item/1)}
  defp item({:step, entry}), do: item(entry)
  defp item(%{label: label, side: side}), do: {label, side}

  defp own(index, id), do: index |> Aspects.own(id) |> brief()

  @nothing {[:place], nil}

  test "a map without intercepts links has nothing at its methods", c do
    index = SdmapWebmap.Facts.aspects([c.exposes], c.by_id)

    assert index == %{
             methods: %{},
             contracts: %{},
             offered: %{},
             callbacks: %{},
             leaving: %{},
             intercepted: %{},
             at_steps: %{},
             elements: %{},
             object: index.object,
             access: index.access,
             possible: MapSet.new(),
             provided: %{}
           }

    assert Aspects.own(index, c.run.id) == @nothing
  end

  test "a link to a class holds for each of its methods", c do
    tx =
      Aspect.intercepts(c.tx, c.class.id,
        phase: "around",
        mechanism: "proxy",
        binding: "annotation",
        settings: %{"transaction" => %{"propagation" => "requires_new"}}
      )

    index = SdmapWebmap.Facts.aspects([tx], c.by_id)
    place = {[:place], "also: Transactions (propagation requires_new)"}
    assert Aspects.own(index, c.run.id) == place
    assert Aspects.own(index, c.helper.id) == place
    assert Aspects.own(index, c.filter.id) == @nothing
  end

  test "a scoped link to a package holds only for the methods of matching classes", c do
    package = c.by_id[c.class.parent]
    bean = Element.new("component", "app", "Service", attributes: %{"framework" => "spring"})
    by_id = Map.put(c.by_id, bean.id, bean)

    advice =
      Aspect.intercepts(c.filter.id, package.id,
        phase: "around",
        mechanism: "proxy",
        binding: "pattern",
        pattern: "execution(* com.shop..*(..))",
        scope: %{"represented_by" => %{"framework" => "spring"}}
      )

    index =
      SdmapWebmap.Facts.aspects([advice, Link.new("represents", bean.id, c.class.id)], by_id)

    # Service is a Spring bean, Filter is not.
    assert own(index, c.run.id) == {[{"Filter.doFilter", [:place]}], nil}
    assert Aspects.own(index, c.filter.id) == @nothing
  end

  test "a call that leaves code passes its client's interceptors, then its contract's", c do
    artifact = c.by_id[c.by_id[c.class.parent].parent]

    channel =
      Element.new("component", "app", "grpc channel orders", name: "orders", parent: artifact.id)

    get =
      Element.new("operation", "app", "grpc Orders/Get", name: "Orders/Get", parent: artifact.id)

    by_id = c.by_id |> Map.put(channel.id, channel) |> Map.put(get.id, get)

    links = [
      Link.new("requests", c.run.id, get.id, %{"clients" => [channel.id]}),
      Link.new("requests", c.helper.id, get.id),
      Aspect.intercepts(c.filter.id, get.id,
        side: "out",
        phase: "before",
        mechanism: "pipeline",
        binding: "global",
        stage: "transport"
      ),
      Aspect.intercepts(c.tx, channel.id,
        phase: "around",
        mechanism: "pipeline",
        binding: "registration",
        stage: "invocation"
      )
    ]

    index = SdmapWebmap.Facts.aspects(links, by_id)

    leaving = &(index |> Aspects.leaving(&1, &2) |> brief())
    assert leaving.(c.run.id, get.id) == {[{"Filter.doFilter", :before}], "also: Transactions"}
    assert leaving.(c.helper.id, get.id) == {[{"Filter.doFilter", :before}], nil}
    assert leaving.(c.run.id, c.operation.id) == {[], nil}

    assert SdmapWebmap.Facts.aspects(Enum.reverse(links), by_id).leaving == index.leaving
  end

  test "a proxy intercepts calls on other objects only", c do
    tx = Aspect.intercepts(c.tx, c.run.id, phase: "around", mechanism: "proxy")
    index = SdmapWebmap.Facts.aspects([tx], c.by_id)

    some = {{[:place], "also: Transactions"}, :always}
    assert Aspects.call(index, c.run.id, c.class.id, nil) == some
    assert Aspects.call(index, c.run.id, c.class.id, c.helper) == {@nothing, :always}

    assert Interceptors.running(index, c.run.id, c.class.id, nil) == [
             {c.run.id, :always},
             {c.tx, :always}
           ]

    # On another object, the class of the caller does not matter.
    on = fn object -> SdmapWebmap.Facts.aspects([tx], c.by_id, fn _from, _to -> object end) end
    assert Aspects.call(on.(:outside), c.run.id, c.class.id, c.helper) == some
    assert Aspects.call(on.(:inside), c.run.id, c.class.id, c.filter) == {@nothing, :always}

    assert Aspects.call(on.(:mixed), c.run.id, c.class.id, c.filter) ==
             {{[:place], "also: Transactions (possible)"}, :always}

    stop = put_in(tx.attributes["proceeds"], "never")
    index = SdmapWebmap.Facts.aspects([stop], c.by_id)

    assert Aspects.call(index, c.run.id, c.class.id, nil) ==
             {{[:place], "also: Transactions (never proceeds)"}, :never}

    assert Interceptors.running(index, c.run.id, c.class.id, nil) == [{c.tx, :always}]
    assert Interceptors.running(index, c.run.id, c.class.id, c.helper) == nil
  end

  test "what holds for the objects of some classes is possible at the method itself", c do
    scope = %{"objects" => ["com.shop.A"]}
    tx = Aspect.intercepts(c.tx, c.run.id, phase: "around", mechanism: "proxy", scope: scope)

    index = SdmapWebmap.Facts.aspects([tx], c.by_id)

    assert Aspects.own(index, c.run.id) ==
             {[:place], "also: Transactions (possible) (on objects of A)"}

    held = &{:outside, %{{c.run.id, c.tx} => &1}}

    on = fn holds ->
      SdmapWebmap.Facts.aspects([tx], c.by_id, fn _from, _to -> held.(holds) end)
    end

    assert Aspects.call(on.(:yes), c.run.id, c.class.id, c.filter) ==
             {{[:place], "also: Transactions (on objects of A)"}, :always}

    assert Aspects.call(on.(:no), c.run.id, c.class.id, c.filter) == {@nothing, :always}
  end

  test "what intercepts an offered contract goes round the activity", c do
    links = [
      c.exposes,
      Aspect.intercepts(c.tx, c.run.id, phase: "around", mechanism: "proxy"),
      Aspect.intercepts(c.filter.id, c.operation.id,
        side: "in",
        phase: "around",
        mechanism: "pipeline",
        binding: "global",
        order: 10
      )
    ]

    index = SdmapWebmap.Facts.aspects(links, c.by_id)

    assert own(index, c.run.id) == {[{"Filter.doFilter", [:place]}], "also: Transactions"}

    # The same, whatever the order of the links.
    assert Aspects.own(SdmapWebmap.Facts.aspects(Enum.reverse(links), c.by_id), c.run.id) ==
             Aspects.own(index, c.run.id)
  end

  test "what runs at a place goes from the outside in by stage before order", c do
    interceptor = c.by_id[c.filter.parent]

    pre =
      Element.new("function", "app", "com.shop.Filter#preHandle()Z",
        name: "preHandle()",
        parent: interceptor.id
      )

    done =
      Element.new("function", "app", "com.shop.Filter#afterCompletion()V",
        name: "afterCompletion()",
        parent: interceptor.id
      )

    by_id = Map.merge(c.by_id, %{pre.id => pre, done.id => done})

    pipeline = fn from, phase, stage, order ->
      Aspect.intercepts(from, c.operation.id,
        side: "in",
        phase: phase,
        mechanism: "pipeline",
        binding: "global",
        stage: stage,
        order: order
      )
    end

    links = [
      c.exposes,
      Aspect.intercepts(c.tx, c.run.id, phase: "around", mechanism: "proxy", order: 0),
      pipeline.(pre.id, "before", "dispatch", 1),
      pipeline.(done.id, "after", "dispatch", 1),
      pipeline.(c.filter.id, "around", "transport", 100)
    ]

    inside = [{"Filter.preHandle", :before}, :place, {"Filter.afterCompletion", :after}]
    expected = {[{"Filter.doFilter", inside}], "also: Transactions"}

    assert own(SdmapWebmap.Facts.aspects(links, by_id), c.run.id) == expected
    assert own(SdmapWebmap.Facts.aspects(Enum.reverse(links), by_id), c.run.id) == expected
  end

  # Service.run writes the table orders through the life of an Order
  # (persist), which Service.helper, a callback after persist, logs to the
  # table order_log; a bulk write has no callbacks.
  test "a call that accesses through the life of objects has its callbacks as steps", c do
    order = Element.new("unit", "app", "com.shop.Order", name: "Order", parent: c.class.parent)
    orders = Element.new("dataset", "app", "sql app orders", name: "orders")
    log = Element.new("dataset", "app", "sql app order_log", name: "order_log")

    bulk =
      Element.new("function", "app", "com.shop.Service#bulk()V",
        name: "bulk()",
        parent: c.class.id
      )

    by_id = Map.merge(c.by_id, Map.new([order, orders, log, bulk], &{&1.id, &1}))
    lifecycle = [%{"entity" => "com.shop.Order", "events" => ["persist"]}]

    links = [
      Link.new("maps", order.id, orders.id),
      Link.new("writes", c.run.id, orders.id, %{"lifecycle" => lifecycle}),
      Link.new("writes", bulk.id, orders.id),
      Link.new("writes", c.helper.id, log.id),
      Aspect.intercepts(c.helper.id, order.id,
        phase: "after_returning",
        mechanism: "callback",
        binding: "annotation",
        event: "persist"
      )
    ]

    index = SdmapWebmap.Facts.aspects(links, by_id)
    call = Aspects.call(index, c.run.id, c.class.id, c.filter)
    assert brief(call) == {{[:place, {"Service.helper", :after}], nil}, :always}
    assert {{[:place, {:step, %{kind: "callbacks", on: ["on persist"]}}], nil}, :always} = call
    assert Aspects.call(index, bulk.id, c.class.id, c.filter) == {@nothing, :always}
    assert SdmapWebmap.Facts.aspects(Enum.reverse(links), by_id) == index

    # What the callback writes is an effect of the call that runs it.
    effects = SdmapWebmap.Facts.effects(links, by_id)
    names = effects.all |> Tuple.to_list() |> Enum.map(&elem(&1, 0))
    assert names == ["order_log", "orders"]
    assert effects.by_method[c.run.id] == places({[1], [0, 1], {[], [], []}})
    assert effects.by_method[bulk.id] == places({[1], [1], {[], [], []}})
  end

  test "a call has the effects of what it runs: of what intercepts it, and of the method", c do
    [orders, log] =
      for t <- ~w(orders log), do: Element.new("dataset", "app", "sql app " <> t, name: t)

    by_id = Map.merge(c.by_id, Map.new([orders, log], &{&1.id, &1}))

    effects = fn proceeds ->
      links = [
        Link.new("calls", c.filter.id, c.run.id),
        Link.new("calls", c.helper.id, c.run.id),
        Link.new("writes", c.run.id, orders.id),
        Link.new("writes", c.operation.id, log.id),
        Aspect.intercepts(
          c.operation.id,
          c.run.id,
          [phase: "around", mechanism: "proxy", binding: "annotation"] ++ proceeds
        )
      ]

      index = SdmapWebmap.Facts.aspects(links, by_id)
      class = &by_id[&1].parent

      intercepted = &Interceptors.running(index, &2, class.(&2), by_id[&1])

      SdmapWebmap.Facts.effects(links, by_id, %{}, %{}, intercepted: intercepted)
    end

    # log is effect 0, orders effect 1.
    found = effects.([])
    assert found.by_method[c.run.id] == places({[1], [1], {[], [], []}})

    assert found.by_method[{c.run.id, for(e <- [c.run, c.operation], do: {e.id, :always})}] ==
             places({[1], [0, 1], {[], [], []}})

    assert found.by_method[c.filter.id] == places({[], [0, 1], {[], [], []}})
    # A call within the class does not pass the proxy.
    assert found.by_method[c.helper.id] == places({[], [1], {[], [], []}})

    assert effects.(proceeds: "never").by_method[c.filter.id] == places({[], [0], {[], [], []}})
  end

  # `filter` runs round `run`: it writes to log on lines 3 and 9, reads
  # flags on line 3 and calls `helper`, which writes orders, on line 9; it
  # goes on on line 5. The class of a method `caller` calls `run`.
  defp round_run(c, filter_attributes, link, opts \\ []) do
    [orders, log, flags] =
      for t <- ~w(orders log flags), do: Element.new("dataset", "app", "sql app " <> t, name: t)

    call = &%{"kind" => "call", "method" => &1, "line" => &2}

    flow = fn calls ->
      nodes = [%{"kind" => "initial"}] ++ calls ++ [%{"kind" => "final"}]
      edges = for i <- 0..length(calls), do: %{"from" => i, "to" => i + 1}
      %{"control_flow" => %{"nodes" => nodes, "edges" => edges}}
    end

    calls = [call.("x.Db#a()V", 3), call.("x.Point#go()V", 5), call.(c.helper.key, 9)]
    filter = %{c.filter | attributes: Map.merge(flow.(calls), filter_attributes)}
    caller_class = Element.new("unit", "app", "com.shop.Caller", name: "Caller")

    caller =
      Element.new("function", "app", "com.shop.Caller#go()V",
        name: "go()",
        parent: caller_class.id,
        attributes:
          flow.([
            Map.merge(
              call.(c.run.key, 7),
              if(opts[:dispatch], do: %{"dispatch" => true}, else: %{})
            )
          ])
      )

    added = [orders, log, flags, filter, caller_class, caller]
    by_id = Map.merge(c.by_id, Map.new(added, &{&1.id, &1}))

    links = [
      Link.new("calls", caller.id, c.run.id),
      Link.new("writes", c.run.id, orders.id),
      Link.new("writes", filter.id, log.id, %{"lines" => [3, 9]}),
      Link.new("reads", filter.id, flags.id, %{"lines" => [3]}),
      Link.new("calls", filter.id, c.helper.id),
      Link.new("writes", c.helper.id, orders.id),
      Aspect.intercepts(filter.id, c.run.id, [mechanism: "proxy", binding: "pattern"] ++ link)
    ]

    links = links ++ Keyword.get(opts, :links, [])

    elements = Map.values(by_id)
    targets = SdmapReach.CallTargets.find(elements, links)
    index = SdmapWebmap.Facts.aspects(links, by_id, SdmapReach.CallTargets.object(targets, by_id))
    class = &by_id[&1].parent

    intercepted = &Interceptors.running(index, &2, class.(&2), by_id[&1])

    proceeds = SdmapUml.Sequence.proceeds(Map.values(by_id), links)
    numbers = by_id |> Map.keys() |> Enum.sort() |> Enum.with_index() |> Map.new()

    env = %{
      by_key: Map.new(Map.values(by_id), &{&1.key, &1}),
      fields: %{},
      by_id: by_id,
      numbers: numbers,
      ids: Map.new(numbers, fn {id, n} -> {n, id} end),
      beans: %{numbers[c.class.id] => numbers[c.class.id]},
      behaviours: MapSet.new(),
      roots: MapSet.new(),
      calls: %{},
      resources: %{},
      files: %{filter.id => "f1"},
      aspects: index,
      dispatch: if(opts[:dispatch], do: SdmapReach.CallTargets.index(targets, elements)),
      effects:
        SdmapWebmap.Facts.effects(links, by_id, %{}, %{},
          intercepted: intercepted,
          proceeds: proceeds
        )
    }

    activity = SdmapWebmap.Activity.build(caller, env, nil)
    names = fn [_, effects | _] -> for [name | _] <- effects, do: name end

    steps =
      for ["action", _line, label, target, _, _, [file | _] = extra | _] <- activity["nodes"],
          do: {label, env.by_id[env.ids[target]].name, file, names.(extra)}

    {steps, activity}
  end

  @goes_on %{"steps" => [%{"layer" => "spring", "kind" => "proceed", "nodes" => [2]}]}

  test "what code does round a call stands before and after it in its bracket", c do
    {steps, activity} = round_run(c, @goes_on, phase: "around")

    assert steps == [
             {"Service.run()", "run()", nil, ["orders"]},
             {"Filter.doFilter", "doFilter()", "f1", []},
             {"before proceed()", "doFilter()", "f1", ["flags", "log"]},
             {"after proceed()", "doFilter()", "f1", ["log", "orders"]}
           ]

    # The bracket names its steps; the flow goes through the call alone.
    assert %{"nodes" => [[1, [[3, [4, nil, 5]]]]]} = activity["aspects"]

    assert activity["edges"] == [[0, 1, nil], [1, 2, nil]]
  end

  test "the branch for a class of object has what holds for that class", c do
    service = fn e -> put_in(e.attributes["access"], ["public"]) end
    subs = for n <- ~w(A B), do: heir("com.shop." <> n, c.class)
    c = %{c | by_id: Map.merge(c.by_id, Map.new([service.(c.run) | subs], &{&1.id, &1}))}
    link = [phase: "before", scope: %{"objects" => ["com.shop.A"]}]

    {_steps, activity} = round_run(c, %{}, link, dispatch: true)
    branches = for [from, to, name] <- activity["edges"], name in ~w(A B), do: {name, from, to}
    assert [{"A", _, a}, {"B", _, b}] = Enum.sort(branches)

    # The step of the advice is in the branch for A alone, and what the
    # other one shows is what the method does itself.
    assert %{"nodes" => [[^a, [step, nil]]]} = activity["aspects"]
    assert List.last(activity["nodes"]) |> Enum.drop(7) == ["on objects of A", "code"]

    effects = fn i ->
      for [n | _] <- activity["nodes"] |> Enum.at(i) |> Enum.at(6) |> Enum.at(1), do: n
    end

    assert {effects.(a), effects.(b)} == {["orders"], ["orders"]}
    assert effects.(step) == ["flags", "log", "orders"]
  end

  defp heir(key, class) do
    attributes = %{"kind" => "class", "access" => ["public"], "super" => class.key}

    Element.new("unit", "app", key,
      name: key |> String.split(".") |> List.last(),
      attributes: attributes
    )
  end

  test "advice before or after a call is one step, also without effects", c do
    all = ["flags", "log", "orders"]
    labels = fn {steps, _} -> for {label, _, _, effects} <- steps, do: {label, effects} end
    call = {"Service.run()", ["orders"]}

    for phase <- ["before", "after"] do
      assert {_, activity} = run = round_run(c, %{}, phase: phase)
      assert labels.(run) == [call, {"Filter.doFilter", all}]
      steps = if phase == "before", do: [3, nil], else: [nil, 3]
      assert activity["aspects"]["nodes"] == [[1, steps]]
    end

    # Where code never goes on, the method does not run.
    assert labels.(round_run(c, %{}, phase: "around", proceeds: "never")) ==
             [
               {"Service.run() (never runs)", []},
               {"Filter.doFilter", []},
               {"before proceed()", all}
             ]
  end

  test "what intercepts the code of a step is a step beside it", c do
    guard = %{c.filter | id: "guard", key: "com.shop.Filter#guard()V", name: "guard()"}
    seen = Element.new("dataset", "app", "sql app seen", name: "seen")
    c = %{c | by_id: Map.merge(c.by_id, %{guard.id => guard, seen.id => seen})}

    round = fn phase, attributes, link ->
      links = [
        Link.new("writes", guard.id, seen.id),
        Aspect.intercepts(guard.id, c.filter.id, phase: phase, mechanism: "weaving")
      ]

      {steps, activity} = round_run(c, attributes, link, links: links)
      [[1, items]] = activity["aspects"]["nodes"]
      {items, for({label, _, _, effects} <- steps, do: {label, effects})}
    end

    all = ["flags", "log", "orders"]
    run = {"Service.run()", ["orders"]}

    assert round.("before", %{}, phase: "after") ==
             {[nil, 3, 4], [run, {"Filter.guard", ["seen"]}, {"Filter.doFilter", all}]}

    # Behind code that goes on comes what runs behind it.
    assert round.("after", @goes_on, phase: "around") ==
             {[[3, [4, nil, 5]], 6],
              [
                run,
                {"Filter.doFilter", []},
                {"before proceed()", ["flags", "log"]},
                {"after proceed()", ["log", "orders"]},
                {"Filter.guard", ["seen"]}
              ]}
  end

  test "where code goes on, it and what it calls to do so lead to the methods", c do
    advice = fn element, key ->
      nodes = [%{"kind" => "initial"}, %{"kind" => "call", "method" => key}]
      step = %{"layer" => "spring", "kind" => "proceed", "nodes" => [1]}
      %{element | attributes: %{"control_flow" => %{"nodes" => nodes}, "steps" => [step]}}
    end

    filter = advice.(c.filter, c.helper.key)
    helper = advice.(c.helper, "x.Point#proceed()V")
    by_id = Map.merge(c.by_id, %{filter.id => filter, helper.id => helper})
    link = Aspect.intercepts(filter.id, c.run.id, phase: "around", mechanism: "proxy")

    assert SdmapWebmap.Facts.aspects([link], by_id).intercepted ==
             %{filter.id => {[c.run.id], 1}, helper.id => {[c.run.id], 1}}
  end

  # Envers runs after an Order or a Customer is persisted: a write of an
  # Order reaches the audit table of orders and REVINFO, not that of
  # customers.
  test "a callback's access for some entities alone is an effect where it runs for them", c do
    parent = c.class.parent
    order = Element.new("unit", "app", "com.shop.Order", name: "Order", parent: parent)
    customer = Element.new("unit", "app", "com.shop.Customer", name: "Customer", parent: parent)

    [orders, orders_aud, customer_aud, revinfo] =
      for t <- ~w(orders orders_aud customer_aud revinfo),
          do: Element.new("dataset", "app", "sql app " <> t, name: t)

    envers = Element.new("component", "app", "aspect hibernate_envers audit", name: "Envers")

    by_id =
      Map.merge(
        c.by_id,
        Map.new(
          [order, customer, orders, orders_aud, customer_aud, revinfo, envers],
          &{&1.id, &1}
        )
      )

    audit = fn entity ->
      Aspect.intercepts(envers.id, entity.id,
        phase: "after_returning",
        mechanism: "callback",
        binding: "annotation",
        event: "persist"
      )
    end

    lifecycle = [%{"entity" => "com.shop.Order", "events" => ["persist"]}]

    links = [
      Link.new("maps", order.id, orders.id),
      Link.new("writes", c.run.id, orders.id, %{"lifecycle" => lifecycle}),
      audit.(order),
      audit.(customer),
      Link.new("writes", envers.id, orders_aud.id, %{"entities" => ["com.shop.Order"]}),
      Link.new("writes", envers.id, customer_aud.id, %{"entities" => ["com.shop.Customer"]}),
      Link.new("writes", envers.id, revinfo.id)
    ]

    effects = SdmapWebmap.Facts.effects(links, by_id)
    names = effects.all |> Tuple.to_list() |> Enum.map(&elem(&1, 0))
    assert names == ["orders", "orders_aud", "revinfo"]
    # Its own write and the audit of orders, then REVINFO through Envers.
    assert effects.by_method[c.run.id] == places({[0, 1], [0, 1, 2], {[], [], []}})
  end

  test "an effect says whether the code has it on every way, what runs with it too", c do
    order = Element.new("unit", "app", "com.shop.Order", name: "Order", parent: c.class.parent)
    envers = Element.new("component", "app", "aspect hibernate_envers audit", name: "Envers")

    [log, orders, orders_aud] =
      for t <- ~w(log orders orders_aud),
          do: Element.new("dataset", "app", "sql app " <> t, name: t)

    # if (new) save(order); log.write();
    flow = %{
      "nodes" => [
        %{"kind" => "initial"},
        %{"kind" => "decision", "line" => 2},
        %{"kind" => "call", "method" => "x.Session#persist(Object)V", "line" => 3},
        %{"kind" => "call", "method" => c.helper.key, "line" => 4},
        %{"kind" => "final"}
      ],
      "edges" =>
        for(
          {from, to} <- [{0, 1}, {1, 2}, {1, 3}, {2, 3}, {3, 4}],
          do: %{"from" => from, "to" => to}
        )
    }

    run = %{c.run | attributes: %{"control_flow" => flow}}

    by_id =
      Map.merge(c.by_id, Map.new([order, envers, log, orders, orders_aud, run], &{&1.id, &1}))

    lifecycle = [%{"entity" => "com.shop.Order", "events" => ["persist"]}]

    links = [
      Link.new("maps", order.id, orders.id),
      Link.new("calls", run.id, c.helper.id),
      Link.new("writes", c.helper.id, log.id),
      Link.new("writes", run.id, orders.id, %{"lifecycle" => lifecycle, "nodes" => [2]}),
      Aspect.intercepts(envers.id, order.id,
        phase: "after_returning",
        mechanism: "callback",
        binding: "annotation",
        event: "persist"
      ),
      Link.new("writes", envers.id, orders_aud.id, %{"entities" => ["com.shop.Order"]}),
      Link.new("calls", c.filter.id, run.id)
    ]

    effects = SdmapWebmap.Facts.effects(links, by_id)
    names = effects.all |> Tuple.to_list() |> Enum.map(&elem(&1, 0))
    assert names == ["log", "orders", "orders_aud"]
    assert effects.by_method[run.id] == places({[1, 2], [0, 1, 2], {[], [1, 2], []}})
    assert effects.by_method[c.filter.id] == places({[], [0, 1, 2], {[], [1, 2], []}})

    env = %{
      by_id: by_id,
      numbers: by_id |> Map.keys() |> Enum.sort() |> Enum.with_index() |> Map.new(),
      effects: effects,
      aspects: SdmapWebmap.Facts.aspects(links, by_id),
      caller: c.filter
    }

    # Deeper: 1. On some ways only: 4.
    assert for(
             [name, _, _, _, deep | _] <- SdmapWebmap.Activity.row_effects(run.id, :always, env),
             do: {name, deep}
           ) ==
             [{"orders", 4}, {"orders_aud", 4}, {"log", 1}]

    assert for(
             [_, _, _, _, deep | _] <- SdmapWebmap.Activity.row_effects(run.id, :possible, env),
             do: deep
           ) ==
             [2, 2, 3]
  end

  # `helper` reads a field, calls a library and calls `run`; `filter`, which
  # writes log, runs at each of these steps as the links say.
  defp at_steps(c, phases) do
    [orders, log] =
      for t <- ~w(orders log), do: Element.new("dataset", "app", "sql app " <> t, name: t)

    nodes = [
      %{"kind" => "initial"},
      %{"kind" => "read", "class" => c.class.key, "field" => "total", "line" => 3},
      %{"kind" => "call", "method" => "x.Library#run()V", "line" => 4},
      %{"kind" => "call", "method" => c.run.key, "line" => 5},
      %{"kind" => "final"}
    ]

    edges = for i <- 0..3, do: %{"from" => i, "to" => i + 1}
    helper = %{c.helper | attributes: %{"control_flow" => %{"nodes" => nodes, "edges" => edges}}}
    by_id = Map.merge(c.by_id, Map.new([orders, log, helper], &{&1.id, &1}))

    links =
      [
        Link.new("calls", helper.id, c.run.id),
        Link.new("writes", c.run.id, orders.id),
        Link.new("writes", c.filter.id, log.id)
      ] ++
        for {node, phase} <- phases do
          Aspect.intercepts(c.filter.id, helper.id,
            phase: phase,
            mechanism: "weaving",
            scope: %{"nodes" => [node]}
          )
        end

    index = SdmapWebmap.Facts.aspects(links, by_id)
    intercepted = &Interceptors.running(index, &2, by_id[&2].parent, by_id[&1])
    numbers = by_id |> Map.keys() |> Enum.sort() |> Enum.with_index() |> Map.new()

    env = %{
      by_key: Map.new(Map.values(by_id), &{&1.key, &1}),
      fields: %{},
      by_id: by_id,
      numbers: numbers,
      ids: Map.new(numbers, fn {id, n} -> {n, id} end),
      beans: %{},
      behaviours: MapSet.new(),
      roots: MapSet.new(),
      calls: %{},
      resources: %{},
      files: %{},
      aspects: index,
      effects: SdmapWebmap.Facts.effects(links, by_id, %{}, %{}, intercepted: intercepted)
    }

    {SdmapWebmap.Activity.build(helper, env, nil), env.effects.by_method[helper.id]}
  end

  test "a step that something intercepts stands alone, whatever it does", c do
    {activity, effects} = at_steps(c, [{1, "before"}, {2, "after"}, {3, "before"}])

    assert [
             ["initial" | _],
             ["internal", 3, nil, nil, _, _, [["read Service.total"] | _]],
             ["internal", 4, nil, nil, _, _, [["Library.run()"] | _]],
             ["action", 5, "Service.run()", _, _, _, [_, [["orders" | _]]]],
             ["final" | _],
             ["action", nil, "Filter.doFilter", _, _, _, [_, [["log" | _]]], nil, "code"],
             ["action", nil, "Filter.doFilter", _, _, _, [_, [["log" | _]]], nil, "code"],
             ["action", nil, "Filter.doFilter", _, _, _, [_, [["log" | _]]], nil, "code"]
           ] = activity["nodes"]

    assert activity["aspects"] == %{
             "own" => [nil],
             "nodes" => [[1, [5, nil]], [2, [nil, 6]], [3, [7, nil]]]
           }

    # The advice is what the method does, too.
    assert effects == places({[], [0, 1], {[], [], []}})
  end

  test "without what intercepts them, the steps are joined as before", c do
    assert %{"nodes" => [["initial" | _], ["internal" | _], ["final" | _]]} =
             activity = c |> at_steps([]) |> elem(0)

    refute Map.has_key?(activity, "aspects")
  end
end
