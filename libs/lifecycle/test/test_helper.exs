# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

ExUnit.start()

defmodule SdmapLifecycle.TestMap do
  @moduledoc """
  Maps of small programs, written by hand as an analyzer of any language
  would: `Order` objects, of which `Orders` stores the `status` in the
  table `orders`.

  A program names its functions, each a list of steps. A function gets the id
  of a record, and one that others call an object `:given` too:

    * `{:find, v}`: `v` is the order with the id, or an exception; a third part
      is the id of another one
    * `{:make, v, status}`: `v` is a new order with the id, or, with `:no_id`
      as a fourth part, without
    * `{:set, v, status}`, `{:save, v}`, `{:delete, v}`, `:delete_id`
    * `{:take, v}`: sets the items of `v`, which no column stores; with a third part
      `:in_new`, the constructor of another object does, that gets `v`
    * `{:set_any, v, status}`: sets the status of an object that the map does not
      know, such as `v`, or, with a class as a fourth part, is of that; the
      status may be `%{"parameter" => 2}`
    * `{:merge, v}`: saves `v` too, but the map does not say what is saved
    * `{:if, v, :in | :not_in, [status], steps, steps}`: by the status of `v`
    * `{:check, how, v, [status], steps, steps}`: the same, but by what another function or
      value tells: `:whole` returns whether it is one of them, `:apart` too, by two returns,
      `:value` gets the status itself, `:this` runs on it, `:partly` also asks for something
      that the map does not tell, as does `:cut`, which was too long, and `:code` compares the number of the constant
    * `{:hidden, steps, steps}`: by something that the map does not tell, and
      `{:maybe, steps, steps}`: by whether a function gave null, which may as well be unknown
    * `{:call, function, v}`, `:throw`, `:return`; a fourth part is a status that
      the function gets as its parameter 2
    * `{:hand, function, v}`: calls it with an object that the map does not know,
      which may be `v`
    * `{:run, function, v}`: hands a lambda with this code to a library, which returns
      after it has run it; with `:maybe` as a fourth part, the map does not say so
    * `{:work, object, v}`: calls `Port.work()`, which has no code, on an
      `object`: `:first` or `:second` (new ones, whose classes have the
      functions `first` and `second` as `work()`), `:below` (of a class that
      extends that of `:first`), `:either` of the first two, or `:unknown`
    * `{:if_null, functions, steps, steps}`: by whether a variable is null that is so
      at first and then has what the calls of `functions` give; or by what the call of one
      function gave
    * `{:return, :null}`, `{:return, :unknown}`, `{:return, function}`: what that gave,
      and `{:return, {:there, v}}`: whether `v` is not null
    * `{:loop, steps}`: any number of times
    * `:undo`: a call that may undo what was written, `:outside`: one of a library that does not
    * `:fail`: a call that answers with an error, `:refuse`: a return of such an answer
  """

  alias SdmapLifecycle
  alias SdmapReach.CallTargets
  alias SdmapSdk.{Element, Link}
  alias SdmapSpec.Contract

  @id %{"parameter" => 0}
  @null %{"constant" => "null"}
  @interface %{"kind" => "interface"}
  @codes %{"NEW" => "1", "PAID" => "2", "SHIPPED" => "3"}
  # A value of which the map does not tell what it is.
  @any %{"field" => "last", "of" => %{"this" => true}}

  def constant(%{} = value), do: value
  def constant(:unknown), do: nil
  def constant(status), do: %{"static" => "x.Status##{status}"}

  @doc """
  What the map of a program says after the evaluation: `usage` of `orders` and
  `runs_after` of each entry. The function `main` serves the entry; option
  `role` is its link, `calls` a function and the ids of what it calls for that
  entry, `cascades` says that saving an order may delete orders, `id`, `status` and `saved` add to what the map says of
  these fields and of saving, `more` gives further elements and links, and
  `shared` evaluates in several processes.
  """
  def usage(program, opts \\ []) do
    {elements, links} = map(program, opts)

    {elements, links} =
      opts[:order] |> ordered(elements, links) |> evaluate(opts[:shared] == true)

    entry = Enum.find(elements, &(&1.key == "http - POST /main"))
    orders = Enum.find(elements, &(&1.name == "orders"))
    link = Enum.find(links, &(&1.to == entry.id))
    names = Map.new(elements, &{&1.id, &1.name})

    {named(orders.attributes["usage"], names), named(link.attributes["runs_after"] || [], names)}
  end

  def evaluate({elements, links}, shared? \\ false) do
    by_id = Map.new(elements, &{&1.id, &1})
    targets = CallTargets.find(elements, links)
    evaluated = SdmapLifecycle.evaluated(elements, links, targets, by_id, shared?)
    SdmapLifecycle.usage(elements, links, evaluated, shared?)
  end

  defp ordered(nil, elements, links), do: {elements, links}
  defp ordered(fun, elements, links), do: {fun.(elements), fun.(links)}

  # Ids as names, so that a test can be read.
  defp named(%{} = map, names), do: Map.new(map, fn {k, v} -> {k, named(v, names)} end)
  defp named(list, names) when is_list(list), do: Enum.map(list, &named(&1, names))
  defp named(value, names), do: Map.get(names, value, value)

  @doc "The elements and links of a program."
  def map(program, opts \\ []) do
    field = &%{"fields" => [%{"name" => &1, "type" => &2}]}
    type = opts[:type] || "x.Status"
    order = unit("x.Order", Map.put(field.("status", type), "super", "x.Base"))
    base = unit("x.Base", field.("items", "x.Set"))
    [store, app, port] = [unit("x.Orders"), unit("x.App"), unit("x.Port", @interface)]
    work = method(port, "work", %{"access" => ["abstract"]})
    table = contract("dataset", "data", "sql", "orders", "orders")
    entry = contract("operation", "service", "http", "POST /main", "POST /main")

    [find, save, merge, delete, delete_id] =
      stored = for name <- ~w(find save merge delete deleteById), do: function(store, name)

    {main, workers, implements} = functions(program, app, work)
    where = [%{"field" => "id", "value" => @id}]
    saved = Map.merge(%{"object" => @id, "if_unset" => ["id"]}, opts[:saved] || %{})
    id = Map.merge(%{"field" => "id", "column" => "id", "key" => true}, opts[:id] || %{})
    made = function(order, "new")
    {more, more_links} = if opts[:more], do: opts[:more].(find, table), else: {[], []}

    links =
      [
        Link.new("maps", order.id, table.id, %{
          "fields" => [
            id,
            %{"field" => "version", "column" => "version", "version" => true},
            Map.merge(
              %{"field" => "status", "column" => "status", "values" => values()},
              opts[:status] || %{}
            )
            |> Map.reject(&match?({_, nil}, &1))
          ]
        }),
        operations("reads", find, table, [
          %{"operation" => "read", "result" => "object", "where" => where}
        ]),
        operations(
          "writes",
          save,
          table,
          [Map.put(saved, "operation", "create"), Map.put(saved, "operation", "update")] ++
            if(opts[:cascades], do: [%{"operation" => "delete", "runs" => "possible"}], else: [])
        ),
        operations("writes", merge, table, [
          %{"operation" => "create"},
          %{"operation" => "update"}
        ]),
        operations("writes", delete, table, [%{"operation" => "delete", "object" => @id}]),
        operations("writes", delete_id, table, [%{"operation" => "delete", "where" => where}]),
        Link.new(opts[:role] || "exposes", main[:main].id, entry.id, served(opts[:calls], main))
      ] ++
        implements ++ calls(Map.values(main), [made, work | stored] ++ Map.values(main))

    elements =
      [order, base, statuses(), store, app, port, work, table, entry, made] ++
        workers ++ stored ++ Map.values(main)

    {elements ++ more, links ++ more_links}
  end

  defp served(nil, _functions), do: %{}
  defp served({name, ids}, functions), do: %{"calls" => %{functions[name].id => ids}}

  # The functions of a program by name, the classes that implement `Port`, and
  # the links of their methods to `work`.
  defp functions(program, app, work) do
    workers = for name <- [:first, :second], is_map_key(program, name), do: {name, worker(name)}

    functions =
      Map.new(program, fn {name, steps} ->
        {class, method} = if workers[name], do: {workers[name], "work"}, else: {app, name}
        {name, function(class, method, flow(steps, app))}
      end)

    maybe = flow([{:hidden, [{:return, :null}], [{:return, :unknown}]}], app)
    functions = Map.put(functions, :maybe, function(app, "maybe", maybe))

    checks =
      for {how, statuses} <- program |> Map.values() |> checks(),
          how != :code,
          uniq: true,
          do: {how, statuses}

    functions =
      for {how, statuses} = check <- checks,
          into: functions,
          do: {check, function(app, check(how, statuses), checking(how, statuses))}

    implements = for {n, _} <- workers, do: Link.new("implements", functions[n].id, work.id)
    below = unit("x.Below", %{"super" => "x.First"})
    {functions, [below | Keyword.values(workers)], implements}
  end

  defp calls(functions, callees) do
    for f <- functions,
        %{"method" => key} = node <- f.attributes["control_flow"]["nodes"],
        callee <- callees,
        callee.key == key,
        uniq: true,
        do: Link.new("calls", f.id, callee.id, Map.take(node, ["dispatch"]))
  end

  # An enum whose constants have a number.
  defp statuses do
    fields =
      for {status, code} <- @codes,
          do: %{"name" => status, "holds" => %{"code" => %{"constant" => code}}}

    unit("x.Status", %{"kind" => "enum", "fields" => fields})
  end

  defp checks({:check, how, _v, statuses, yes, no}),
    do: [{how, statuses} | checks([yes, no])]

  defp checks(steps) when is_list(steps), do: Enum.flat_map(steps, &checks/1)
  defp checks(step) when is_tuple(step), do: step |> Tuple.to_list() |> checks()
  defp checks(_step), do: []

  defp check(how, statuses), do: "#{how}#{:erlang.phash2(statuses)}"

  # The code of a function that tells whether a status is one of some.
  defp checking(how, statuses) do
    values = Enum.map(statuses, &constant/1)

    read = %{
      "kind" => "read",
      "class" => "x.Order",
      "field" => "status",
      "of" => %{"parameter" => 1}
    }

    {nodes, tested} =
      case how do
        :value -> {[], %{"parameter" => 0}}
        :this -> {[], %{"this" => true}}
        _ -> {[read], %{"node" => 1}}
      end

    [yes, no] = for how <- ["in", "not_in"], do: %{"tests" => tested, how => values}
    [true_, false_] = for text <- ["1", "0"], do: %{"constant" => text}

    ways = [%{"value" => false_, "when" => [no]}, %{"value" => true_, "when" => [yes]}]

    {nodes, edges} =
      if how == :apart,
        do:
          {nodes ++
             [%{"kind" => "decision"}] ++
             for(v <- [true_, false_], do: %{"kind" => "return", "value" => v}),
           [edge(0, 1, nil), edge(1, 2, nil), edge(2, 3, yes), edge(2, 4, no)]},
        else:
          {nodes ++ [%{"kind" => "return", "by_way" => ways ++ unsaid(how, false_)}],
           for(i <- 0..length(nodes), do: edge(i, i + 1, nil))}

    %{"nodes" => [%{"kind" => "initial"} | nodes], "edges" => edges, "regions" => []}
  end

  defp unsaid(:partly, value), do: [%{"value" => value, "when" => []}]
  defp unsaid(:cut, value), do: [%{"value" => value, "when" => [], "cut" => true}]
  defp unsaid(_how, _value), do: []

  defp values,
    do: for(s <- ~w(NEW PAID SHIPPED), do: %{"value" => constant(s), "stored" => s})

  defp operations(type, from, to, list),
    do: Link.new(type, from.id, to.id, %{"operations" => list})

  defp unit(key, attributes \\ %{}),
    do: Element.new("unit", "app", key, name: key, attributes: attributes)

  defp contract(type, concept, technology, address, name),
    do:
      Element.new(type, "app", Contract.key(technology, nil, address),
        name: name,
        attributes: %{"contract" => Contract.attribute(concept, technology, nil, address)}
      )

  def function(unit, name, flow \\ nil),
    do: method(unit, name, if(flow, do: %{"control_flow" => flow}, else: %{}))

  defp method(unit, name, attributes),
    do:
      Element.new("function", "app", "#{unit.key}##{name}()",
        name: "#{name}",
        parent: unit.id,
        attributes: attributes
      )

  defp worker(name), do: unit(worker_key(name), %{"interfaces" => ["x.Port"]})
  defp worker_key(name), do: "x." <> String.capitalize("#{name}")

  # ---- The flow of the steps ----

  defp flow(steps, app) do
    start = %{nodes: [%{"kind" => "initial"}], edges: [], open: [{0, nil}], app: app, regions: []}
    done = steps |> steps(start, %{given: %{"parameter" => 1}}) |> elem(0) |> node("return")

    %{
      "nodes" => done.nodes |> Enum.reverse() |> Enum.with_index(&Map.put_new(&1, "line", &2)),
      "edges" => Enum.reverse(done.edges),
      "regions" => done.regions
    }
  end

  defp steps(steps, flow, vars),
    do: Enum.reduce(steps, {flow, vars}, fn step, {flow, vars} -> step(step, flow, vars) end)

  # Behind an exception or a `return`, no code runs.
  defp step(_step, %{open: []} = flow, vars), do: {flow, vars}

  defp step({:find, v}, flow, vars), do: step({:find, v, @id}, flow, vars)

  defp step({:find, v, id}, flow, vars) do
    flow = call(flow, "x.Orders#find()", [id])
    found = last(flow)
    test = %{"tests" => found, "in" => [%{"constant" => "null"}]}
    get = %{"method" => "lib.Optional#get()", "standard_library" => true}
    get = Map.merge(get, %{"on" => found, "same_as" => found})
    flow = node(flow, "call", Map.put(get, "throws_if", test))
    {flow, Map.put(vars, v, last(flow))}
  end

  defp step({:make, v, status}, flow, vars) do
    {flow, vars} = step({:make, v, status, :no_id}, flow, vars)
    {write(flow, vars[v], "id", @id), vars}
  end

  defp step({:make, v, status, :no_id}, flow, vars) do
    flow = node(flow, "create", %{"class" => "x.Order", "method" => "x.Order#new()"})
    made = last(flow)
    {write(flow, made, "status", constant(status)), Map.put(vars, v, made)}
  end

  defp step({:set, v, status}, flow, vars),
    do: {write(flow, vars[v], "status", constant(status)), vars}

  defp step({:take, v}, flow, vars),
    do: {write(flow, vars[v], "items", %{"constant" => "null"}), vars}

  defp step({:take, v, :in_new}, flow, vars),
    do: {node(flow, "create", %{"method" => "x.App#taking()", "from" => [@id, vars[v]]}), vars}

  defp step({:set_any, v, status}, flow, vars),
    do: step({:set_any, v, status, "x.Order"}, flow, vars)

  defp step({:set_any, _v, status, class}, flow, vars),
    do: {write(flow, @any, "status", constant(status), class), vars}

  defp step({:save, v}, flow, vars), do: {call(flow, "x.Orders#save()", [vars[v]]), vars}
  defp step({:merge, v}, flow, vars), do: {call(flow, "x.Orders#merge()", [vars[v]]), vars}
  defp step({:delete, v}, flow, vars), do: {call(flow, "x.Orders#delete()", [vars[v]]), vars}
  defp step(:delete_id, flow, vars), do: {call(flow, "x.Orders#deleteById()", [@id]), vars}

  defp step({:call, name, v, status}, flow, vars),
    do: {call(flow, "x.App##{name}()", [@id, vars[v], constant(status)]), vars}

  defp step({:call, name, v}, flow, vars),
    do: {call(flow, "x.App##{name}()", [@id, vars[v]]), vars}

  defp step({:run, name, v}, flow, vars),
    do: step({:run, name, v, %{"awaited" => true}}, flow, vars)

  defp step({:run, name, v, :maybe}, flow, vars), do: step({:run, name, v, %{}}, flow, vars)

  defp step({:run, name, v, more}, flow, vars) do
    lambda = %{"method" => "x.App##{name}()", "from" => [@id, vars[v]], "lambda" => true}
    flow = node(flow, "call", Map.merge(lambda, more))
    {call(flow, "lib.Tx#run()", [last(flow)]), vars}
  end

  defp step({:hand, name, _v}, flow, vars),
    do: {call(flow, "x.App##{name}()", [@id, @any]), vars}

  defp step({:work, object, v}, flow, vars) do
    objects = %{either: [:first, :second], unknown: []} |> Map.get(object, [object])

    {values, flow} =
      Enum.map_reduce(objects, flow, fn name, flow ->
        class = worker_key(name)
        flow = node(flow, "create", %{"class" => class, "method" => class <> "#new()"})
        {last(flow), flow}
      end)

    on =
      case values do
        [] -> %{"parameter" => 2}
        [one] -> one
        several -> %{"one_of" => several}
      end

    more = %{
      "method" => "x.Port#work()",
      "dispatch" => true,
      "on" => on,
      "from" => [@id, vars[v]]
    }

    {node(flow, "call", more), vars}
  end

  defp step(:throw, flow, vars), do: {%{node(flow, "throw") | open: []}, vars}

  defp step(:refuse, flow, vars),
    do: {%{node(flow, "return", %{"outcome" => "error"}) | open: []}, vars}

  defp step(:fail, flow, vars),
    do: {node(flow, "call", %{"method" => "lib.Answer#fail()", "outcome" => "error"}), vars}

  defp step(:undo, flow, vars),
    do: {node(flow, "call", %{"method" => "lib.Tx#undo()", "undoes" => "possible"}), vars}

  defp step(:outside, flow, vars),
    do: {node(flow, "call", %{"method" => "lib.Log#log()"}), vars}

  defp step(:return, flow, vars), do: {%{node(flow, "return") | open: []}, vars}

  defp step({:if, v, how, statuses, yes, no}, flow, vars) do
    field = %{"class" => "x.Order", "field" => "status", "of" => vars[v]}
    flow = flow |> node("read", field)
    asked = &%{"tests" => last(flow), "#{&1}" => Enum.map(statuses, fn s -> constant(s) end)}
    other = if how == :in, do: :not_in, else: :in
    branch(flow, vars, {asked.(how), yes}, {asked.(other), no})
  end

  defp step({:check, how, v, statuses, yes, no}, flow, vars) do
    flow = node(flow, "read", %{"class" => "x.Order", "field" => "status", "of" => vars[v]})
    status = last(flow)
    call = &%{"method" => "x.App##{check(how, statuses)}()", "from" => &1}

    flow =
      case how do
        :code -> node(flow, "read", %{"class" => "x.Status", "field" => "code", "of" => status})
        :value -> node(flow, "call", call.([status]))
        :this -> node(flow, "call", Map.put(call.([]), "on", status))
        _ -> node(flow, "call", call.([@id, vars[v]]))
      end

    wanted = if how == :code, do: Enum.map(statuses, &@codes[&1]), else: ["1"]
    asked = &%{"tests" => last(flow), &1 => for(w <- wanted, do: %{"constant" => w})}
    branch(flow, vars, {asked.("in"), yes}, {asked.("not_in"), no})
  end

  defp step({:return, {:there, v}}, flow, vars) do
    ways =
      for {answer, how} <- [{"1", "not_in"}, {"0", "in"}],
          test = %{"tests" => vars[v], how => [@null]},
          do: %{"value" => %{"constant" => answer}, "when" => [test]}

    {%{node(flow, "return", %{"by_way" => ways}) | open: []}, vars}
  end

  defp step({:return, value}, flow, vars) do
    value =
      case value do
        :null -> @null
        :unknown -> nil
        function -> hd(results(flow, [function]))
      end

    {%{node(flow, "return", %{"value" => value}) | open: []}, vars}
  end

  defp step({:if_null, functions, yes, no}, flow, vars) do
    result =
      if is_atom(functions),
        do: hd(results(flow, [functions])),
        else: %{"one_of" => [@null | results(flow, functions)]}

    asked = &%{"tests" => result, &1 => [@null]}
    branch(flow, vars, {asked.("in"), yes}, {asked.("not_in"), no})
  end

  defp step({:maybe, yes, no}, flow, vars),
    do: flow |> call("x.App#maybe()", [@id]) |> then(&step({:if_null, :maybe, yes, no}, &1, vars))

  defp step({:hidden, yes, no}, flow, vars), do: branch(flow, vars, {nil, yes}, {nil, no})

  defp step({:loop, steps}, flow, vars) do
    flow = node(flow, "decision")
    [{decision, _}] = flow.open
    {round, _} = steps(steps, flow, vars)
    back = for {from, test} <- round.open, do: edge(from, decision, test)
    {%{round | edges: back ++ round.edges, open: [{decision, nil}]}, vars}
  end

  defp step({:try, steps, handler}, flow, vars) do
    first = length(flow.nodes)
    {tried, _} = steps(steps, flow, vars)
    last = length(tried.nodes)
    # The node of the handler has no edge to it.
    caught = node(%{tried | open: [{nil, nil}]}, "decision")
    {done, _} = steps(handler, %{caught | open: [{last, nil}]}, vars)

    region = %{"nodes" => Enum.to_list(first..(last - 1)//1), "handler" => last}
    edges = Enum.reject(done.edges, &(&1["from"] == nil))

    {%{done | edges: edges, open: tried.open ++ done.open, regions: [region | done.regions]},
     vars}
  end

  # What the last calls of these functions gave.
  defp results(flow, functions) do
    for name <- functions,
        key = if(name == :find, do: "x.Orders#find()", else: "x.App##{name}()"),
        back = Enum.find_index(flow.nodes, &(&1["method"] == key)),
        do: %{"node" => length(flow.nodes) - 1 - back}
  end

  defp branch(flow, vars, {test, yes}, {opposite, no}) do
    %{open: [{decision, _}]} = flow = node(flow, "decision")
    {yes, _} = steps(yes, %{flow | open: [{decision, test}]}, vars)
    {no, _} = steps(no, %{yes | open: [{decision, opposite}]}, vars)
    {%{no | open: yes.open ++ no.open}, vars}
  end

  defp write(flow, object, field, value, class \\ "x.Order"),
    do:
      node(
        flow,
        "write",
        # As a map leaves out what is not known.
        for(
          {key, held} <- %{"class" => class, "field" => field, "of" => object, "value" => value},
          held != nil,
          into: %{},
          do: {key, held}
        )
      )

  defp call(flow, key, from), do: node(flow, "call", %{"method" => key, "from" => from})

  defp last(flow), do: %{"node" => length(flow.nodes) - 1}

  defp node(flow, kind, more \\ %{})
  defp node(%{open: []} = flow, _kind, _more), do: flow

  defp node(flow, kind, more) do
    i = length(flow.nodes)

    %{
      flow
      | nodes: [Map.put(more, "kind", kind) | flow.nodes],
        edges: for({from, test} <- flow.open, do: edge(from, i, test)) ++ flow.edges,
        open: [{i, nil}]
    }
  end

  defp edge(from, to, nil), do: %{"from" => from, "to" => to}
  defp edge(from, to, test), do: %{"from" => from, "to" => to, "when" => test}
end
