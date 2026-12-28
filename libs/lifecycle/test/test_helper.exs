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

    * `{:find, v}`: `v` is the order with the id, or an exception
    * `{:make, v, status}`: `v` is a new order with the id, or, with `:no_id`
      as a fourth part, without
    * `{:set, v, status}`, `{:save, v}`, `{:delete, v}`, `:delete_id`
    * `{:merge, v}`: saves `v` too, but the map does not say what is saved
    * `{:if, v, :in | :not_in, [status], steps, steps}`: by the status of `v`
    * `{:hidden, steps, steps}`: by something that the map does not tell
    * `{:call, function, v}`, `:throw`, `:return`
    * `{:loop, steps}`: any number of times
  """

  alias SdmapLifecycle
  alias SdmapReach.CallTargets
  alias SdmapSdk.{Element, Link}
  alias SdmapSpec.Contract

  @id %{"parameter" => 0}

  def constant(status), do: %{"static" => "x.Status##{status}"}

  @doc """
  What the map of a program says after the evaluation: `usage` of `orders` and
  `runs_after` of each entry. The function `main` serves the entry; option
  `role` is its link, `id`, `status` and `saved` add to what the map says of
  these fields and of saving, and `more` gives further elements and links.
  """
  def usage(program, opts \\ []) do
    {elements, links} = map(program, opts)
    {elements, links} = opts[:order] |> ordered(elements, links) |> evaluate()
    entry = Enum.find(elements, &(&1.key == "http - POST /main"))
    orders = Enum.find(elements, &(&1.name == "orders"))
    link = Enum.find(links, &(&1.to == entry.id))
    names = Map.new(elements, &{&1.id, &1.name})

    {named(orders.attributes["usage"], names), named(link.attributes["runs_after"] || [], names)}
  end

  def evaluate({elements, links}) do
    by_id = Map.new(elements, &{&1.id, &1})
    SdmapLifecycle.usage(elements, links, CallTargets.find(elements, links), by_id)
  end

  defp ordered(nil, elements, links), do: {elements, links}
  defp ordered(fun, elements, links), do: {fun.(elements), fun.(links)}

  # Ids as names, so that a test can be read.
  defp named(%{} = map, names), do: Map.new(map, fn {k, v} -> {k, named(v, names)} end)
  defp named(list, names) when is_list(list), do: Enum.map(list, &named(&1, names))
  defp named(value, names), do: Map.get(names, value, value)

  @doc "The elements and links of a program."
  def map(program, opts \\ []) do
    order = unit("x.Order", %{"fields" => [%{"name" => "status", "type" => "x.Status"}]})
    [store, app] = [unit("x.Orders"), unit("x.App")]
    table = contract("dataset", "data", "sql", "orders", "orders")
    entry = contract("operation", "service", "http", "POST /main", "POST /main")

    [find, save, merge, delete, delete_id] =
      stored = for name <- ~w(find save merge delete deleteById), do: function(store, name)

    main = for {name, steps} <- program, do: {name, function(app, name, flow(steps, app))}
    ids = Map.new(main, fn {name, f} -> {name, f.id} end)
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
          ]
        }),
        operations("reads", find, table, [
          %{"operation" => "read", "result" => "object", "where" => where}
        ]),
        operations("writes", save, table, [
          Map.put(saved, "operation", "create"),
          Map.put(saved, "operation", "update")
        ]),
        operations("writes", merge, table, [
          %{"operation" => "create"},
          %{"operation" => "update"}
        ]),
        operations("writes", delete, table, [%{"operation" => "delete", "object" => @id}]),
        operations("writes", delete_id, table, [%{"operation" => "delete", "where" => where}]),
        Link.new(opts[:role] || "exposes", ids[:main], entry.id)
      ] ++
        for {_, f} <- main,
            %{"method" => key} <- f.attributes["control_flow"]["nodes"],
            callee <- [made | stored] ++ Enum.map(main, &elem(&1, 1)),
            callee.key == key,
            uniq: true,
            do: Link.new("calls", f.id, callee.id)

    elements = [order, store, app, table, entry, made] ++ stored ++ Enum.map(main, &elem(&1, 1))
    {elements ++ more, links ++ more_links}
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
    do:
      Element.new("function", "app", "#{unit.key}##{name}()",
        name: "#{name}",
        parent: unit.id,
        attributes: if(flow, do: %{"control_flow" => flow}, else: %{})
      )

  # ---- The flow of the steps ----

  defp flow(steps, app) do
    start = %{nodes: [%{"kind" => "initial"}], edges: [], open: [{0, nil}], app: app}
    done = steps |> steps(start, %{given: %{"parameter" => 1}}) |> elem(0) |> node("return")

    %{
      "nodes" => done.nodes |> Enum.reverse() |> Enum.with_index(&Map.put_new(&1, "line", &2)),
      "edges" => Enum.reverse(done.edges),
      "regions" => []
    }
  end

  defp steps(steps, flow, vars),
    do: Enum.reduce(steps, {flow, vars}, fn step, {flow, vars} -> step(step, flow, vars) end)

  # Behind an exception or a `return`, no code runs.
  defp step(_step, %{open: []} = flow, vars), do: {flow, vars}

  defp step({:find, v}, flow, vars) do
    flow = call(flow, "x.Orders#find()", [@id])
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

  defp step({:save, v}, flow, vars), do: {call(flow, "x.Orders#save()", [vars[v]]), vars}
  defp step({:merge, v}, flow, vars), do: {call(flow, "x.Orders#merge()", [vars[v]]), vars}
  defp step({:delete, v}, flow, vars), do: {call(flow, "x.Orders#delete()", [vars[v]]), vars}
  defp step(:delete_id, flow, vars), do: {call(flow, "x.Orders#deleteById()", [@id]), vars}

  defp step({:call, name, v}, flow, vars),
    do: {call(flow, "x.App##{name}()", [@id, vars[v]]), vars}

  defp step(:throw, flow, vars), do: {%{node(flow, "throw") | open: []}, vars}
  defp step(:return, flow, vars), do: {%{node(flow, "return") | open: []}, vars}

  defp step({:if, v, how, statuses, yes, no}, flow, vars) do
    field = %{"class" => "x.Order", "field" => "status", "of" => vars[v]}
    flow = flow |> node("read", field)
    asked = &%{"tests" => last(flow), "#{&1}" => Enum.map(statuses, fn s -> constant(s) end)}
    other = if how == :in, do: :not_in, else: :in
    branch(flow, vars, {asked.(how), yes}, {asked.(other), no})
  end

  defp step({:hidden, yes, no}, flow, vars), do: branch(flow, vars, {nil, yes}, {nil, no})

  defp step({:loop, steps}, flow, vars) do
    flow = node(flow, "decision")
    [{decision, _}] = flow.open
    {round, _} = steps(steps, flow, vars)
    back = for {from, test} <- round.open, do: edge(from, decision, test)
    {%{round | edges: back ++ round.edges, open: [{decision, nil}]}, vars}
  end

  defp branch(flow, vars, {test, yes}, {opposite, no}) do
    %{open: [{decision, _}]} = flow = node(flow, "decision")
    {yes, _} = steps(yes, %{flow | open: [{decision, test}]}, vars)
    {no, _} = steps(no, %{yes | open: [{decision, opposite}]}, vars)
    {%{no | open: yes.open ++ no.open}, vars}
  end

  defp write(flow, object, field, value),
    do:
      node(flow, "write", %{
        "class" => "x.Order",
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
