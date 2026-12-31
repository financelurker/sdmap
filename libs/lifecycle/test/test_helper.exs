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
    * `{:hidden, steps, steps}`: by something that the map does not tell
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
      at first and then has what the calls of `functions` give
    * `{:return, :null}`, `{:return, function}`: what that gave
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
  # A value of which the map does not tell what it is.
  @any %{"field" => "last", "of" => %{"this" => true}}

  def constant(%{} = value), do: value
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
    order = unit("x.Order", Map.put(field.("status", "x.Status"), "super", "x.Base"))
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
      [order, base, store, app, port, work, table, entry, made] ++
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

  defp step({:return, value}, flow, vars) do
    value = if value == :null, do: @null, else: hd(results(flow, [value]))

    {%{node(flow, "return", %{"value" => value}) | open: []}, vars}
  end

  defp step({:if_null, functions, yes, no}, flow, vars) do
    result = %{"one_of" => [@null | results(flow, functions)]}
    asked = &%{"tests" => result, &1 => [@null]}
    branch(flow, vars, {asked.("in"), yes}, {asked.("not_in"), no})
  end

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
      node(flow, "write", %{
        "class" => class,
        "field" => field,
        "of" => object,
        "value" => value
      })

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
