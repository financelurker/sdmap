# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapLifecycle.Plan do
  @moduledoc """
  The code of a function as the evaluation walks it: which function each call
  runs, and in which order the nodes come. The nodes in a loop, and those whose
  exceptions the code catches and goes on, are one block: what they do is only
  possible (`loop`, `catch`), but not what comes before and after. A handler
  that always ends with an exception itself does not count: where the function
  gets to its end, nothing was caught. A lambda that a call surely runs (`awaited`)
  is a call in its place. `hinders` says why the values cannot be
  followed from the beginning to the end, and where:

    * `catch`: a handler catches exceptions of code that the map does not name;
    * `size`: the map does not have all of the code;
    * `no_code`: it has none.
  """

  alias SdmapLifecycle.Model
  alias SdmapReach.{CalleesFirst, CallTargets, Order, Origins, Passing}
  alias SdmapSdk.Aspect.Index
  alias SdmapSdk.Element

  @enforce_keys [
    :id,
    :method,
    :class,
    :nodes,
    :next,
    :then,
    :ways,
    :order,
    :blocks,
    :calls,
    :rest,
    :hinders,
    :thrown_on,
    :handlers,
    :followed,
    :undone,
    :undoes?
  ]
  defstruct @enforce_keys

  @typedoc """
  What a call runs: one function, or whatever the step leads to
  (`SdmapReach.CallTargets.steps/4`), with the reason: `dispatch` where the
  map does not tell which function runs, `calls` where code round it may keep
  it from running or catch its exceptions. `thrown_on` are the nodes at which
  handlers begin that always throw on: only an exception leads there.
  `undoes?` says whether a handler calls something that may undo what was
  written, such as by a rollback. `handlers` are the nodes at which those begin that go
  on, `followed` the nodes of blocks after which another one of the block may throw,
  and `undone` the steps that write what an exception after them undoes.
  """
  @type call :: {:one | String.t(), String.t() | {:reading, String.t()} | tuple()}

  @typedoc "A reason, and the line."
  @type why :: {String.t(), non_neg_integer() | nil}

  @type t :: %__MODULE__{
          id: String.t(),
          method: String.t(),
          class: String.t(),
          nodes: [{non_neg_integer(), map()}],
          next: %{non_neg_integer() => [map()]},
          then: %{non_neg_integer() => [non_neg_integer()]},
          ways: %{non_neg_integer() => [map()]},
          order: [non_neg_integer()],
          blocks: %{non_neg_integer() => {[non_neg_integer()], why()}},
          calls: %{non_neg_integer() => call()},
          rest: [String.t() | tuple()],
          hinders: why() | nil,
          thrown_on: [non_neg_integer()],
          handlers: %{non_neg_integer() => true},
          followed: %{non_neg_integer() => true},
          undone: [String.t() | tuple()],
          undoes?: boolean()
        }

  # Interceptors of a framework that go on to what they intercept, or
  # reject the call before. A cache that may answer itself says so (`proceeds`).
  @going_on ~w(audit caching lifecycle observability rate_limit security transaction validation)

  @spec new(Element.t(), Model.t()) :: t()
  def new(%Element{id: id} = function, model) do
    flow = answering(function.attributes["control_flow"] || %{"nodes" => [], "edges" => []})
    nodes = flow["nodes"] |> with_awaited(flow) |> Enum.with_index(&{&2, &1})
    next = Enum.group_by(flow["edges"], & &1["from"])
    steps = Map.get(model.steps, id, [])
    by_called = for step <- steps, to = called(step), into: %{}, do: {to, step}
    callees = Map.get(model.callees, id, %{})

    called =
      for {i, %{"method" => key} = node} <- nodes,
          node["lambda"] != true,
          to = callees[key],
          step = by_called[to],
          do: {i, step, call(step, to, function, model)}

    used = MapSet.new(called, &elem(&1, 1))

    # What runs round the one method of a dispatched call.
    round =
      for {_i, step, {:one, _}} <- called,
          is_tuple(step),
          outer <- model.steps[step],
          is_tuple(outer),
          uniq: true,
          do: outer

    then = targets(next)
    regions = flow["regions"] || []
    {caught, thrown_on} = Enum.split_with(regions, going_on(regions, nodes, next, id, model))
    lines = Map.new(nodes, fn {i, node} -> {i, node["line"]} end)
    {ranges, whole} = caught |> ranges(nodes) |> Enum.split_with(&(elem(&1, 0) != []))
    # One in code whose exceptions are caught is part of that block.
    caught_too = for {range, _} <- ranges, i <- range, into: %{}, do: {i, true}
    thrown_on = for r <- thrown_on, i = r["handler"], not is_map_key(caught_too, i), do: i
    {order, blocks, first, joined} = in_order([0 | thrown_on], next, ranges, lines)
    handlers = regions |> Enum.map(& &1["handler"]) |> Origins.leading(then)

    %__MODULE__{
      id: id,
      # What the map names: a variant is not in it.
      method: Map.get(model.methods, id, id),
      class: function.key |> String.split("#") |> hd(),
      nodes: nodes,
      next: next,
      then: then,
      ways: joined,
      order: order,
      blocks: blocks,
      calls: Map.new(called, fn {i, _step, call} -> {i, call} end),
      rest: Enum.reject(steps, &(&1 in used)) ++ round,
      hinders: hinders(flow, whole, lines),
      thrown_on: thrown_on |> Enum.uniq() |> Enum.map(&Map.get(first, &1, &1)),
      handlers: Map.new(caught, &{&1["handler"], true}),
      followed: followed(blocks, next, Map.new(nodes)),
      undone: undone(called, id, model),
      undoes?: undoes?(for({i, node} <- nodes, is_map_key(handlers, i), do: node), id, model)
    }
  end

  # A lambda that a call runs before it returns, as a call of the lambda there.
  defp with_awaited(nodes, flow) do
    if Enum.any?(nodes, &(&1["awaited"] == true)), do: awaited(nodes, flow), else: nodes
  end

  defp awaited(nodes, flow) do
    at = List.to_tuple(nodes)
    runs = Order.runs(flow)

    at_calls =
      for {%{"awaited" => true} = lambda, i} <- Enum.with_index(nodes),
          call = elem(at, runs[i]),
          others = List.wrap(call["from"]) -- [%{"node" => i}],
          Enum.all?(others, &is_map_key(&1, "constant")),
          there = lambda |> Map.delete("lambda") |> Map.put("line", call["line"]),
          step <- [{i, %{"kind" => "update"}}, {runs[i], there}],
          into: %{},
          do: step

    for {node, i} <- Enum.with_index(nodes), do: Map.get(at_calls, i, node)
  end

  defp undone(called, id, model),
    do: for({_i, step, _} <- called, is_map_key(model.undone, {id, called(step)}), do: step)

  defp undoes?(nodes, id, model), do: Enum.any?(nodes, &Model.undoes?(model, id, &1))

  # In each block, back from the nodes that may throw.
  defp followed(blocks, next, nodes) do
    for {_, {inside, _why}} <- blocks, reduce: %{} do
      followed ->
        inner = Map.new(inside, &{&1, true})

        edges =
          for i <- inside, %{"to" => to} <- next[i] || [], is_map_key(inner, to), do: {to, i}

        back = Enum.group_by(edges, &elem(&1, 0), &elem(&1, 1))
        last = for i <- inside, throws?(nodes[i]), from <- back[i] || [], do: from
        Origins.leading(last, back, followed)
    end
  end

  defp throws?(node), do: node["kind"] == "throw" or is_map_key(node, "throws_if") or calls?(node)

  # The error answer in `try { response.sendError(503); } catch (Exception e) {}`:
  # what follows an exception of it follows the error answer.
  defp answering(%{"regions" => [_ | _] = regions} = flow) do
    at = List.to_tuple(flow["nodes"])
    failed? = &match?(%{"kind" => "call", "outcome" => "error"}, elem(at, &1))
    passes? = &(elem(at, &1)["kind"] != "throw" and not calls?(elem(at, &1)))

    {own, others} =
      Enum.split_with(regions, fn %{"nodes" => inside} ->
        Enum.any?(inside, failed?) and Enum.all?(inside, &(failed?.(&1) or passes?.(&1)))
      end)

    edges =
      for r <- own,
          i <- r["nodes"],
          failed?.(i),
          i != r["handler"],
          do: %{"from" => i, "to" => r["handler"]}

    %{flow | "regions" => others, "edges" => flow["edges"] ++ edges}
  end

  defp answering(flow), do: flow

  defp calls?(%{"kind" => "call"} = node),
    do: node["constructor"] != true and node["standard_library"] != true

  defp calls?(_node), do: false

  defp called(step) when is_binary(step), do: step
  defp called(step) when is_binary(elem(step, 0)), do: elem(step, 0)
  defp called(_step), do: nil

  defp call(step, to, function, model) do
    case if(step == to, do: to, else: one(step, {function.id, to}, model)) do
      nil -> {"dispatch", step}
      one -> if goes_on?(function, to, one, model), do: {:one, one}, else: {"calls", step}
    end
    |> reading({function.id, to} in model.reading, model)
  end

  @doc "The function of a call, in any transaction."
  @spec function(String.t() | {:reading, String.t()}) :: String.t()
  def function({:reading, id}), do: id
  def function(id), do: id

  # A call in a transaction that only reads (`SdmapLifecycle.Model.reading/2`).
  defp reading({:one, id}, true, model),
    do: if(Model.reading(model, id), do: {:one, {:reading, id}}, else: {:one, id})

  defp reading(call, _reading?, _model), do: call

  # The function that a dispatched call surely runs, or nil. One without code
  # that does something in the map, such as the proxy of a repository, counts
  # as another one that may run (`:said`, see `SdmapLifecycle.Model`).
  defp one(step, call, model) do
    steps = Map.get(model.steps, step, [])
    ids = for id <- steps, :said not in steps, is_binary(id), do: id
    {code, none} = Enum.split_with(ids, &Model.code?(model.by_id[&1]))

    case {code, ids} do
      {_, [one]} ->
        one

      {[one], _} ->
        if sure?(step, one, call, model) and Enum.all?(none, &idle?(&1, model)), do: one

      _ ->
        nil
    end
  end

  defp sure?(step, one, call, model) do
    named = if is_list(elem(step, 1)), do: elem(step, 1)
    reached = if elem(step, 1), do: [one]
    one in CallTargets.sure(reached, named, model.certain[call])
  end

  defp idle?(id, model),
    do:
      not is_map_key(model.accesses, id) and Map.get(model.steps, id, []) == [] and
        Index.interceptors(model.index, id) == []

  # Whether what intercepts the call surely goes on, and lets exceptions pass.
  defp goes_on?(caller, to, callee, model) do
    class = with %Element{parent: parent} <- model.by_id[callee], do: parent

    case Index.interceptors(model.index, callee) do
      [] ->
        true

      links ->
        links = Passing.through(links, model.passing[{caller.id, to}], caller.parent, class)
        {_, runs} = Index.runs(links)
        runs == :always and Enum.all?(links, &passes_on?(model.by_id[&1.from]))
    end
  end

  @doc "Whether code that intercepts a place catches no exception and always goes on, as far as its code tells."
  @spec passes_on?(Element.t() | nil) :: boolean()
  def passes_on?(%Element{attributes: %{"control_flow" => flow}}), do: flow["regions"] == []

  def passes_on?(%Element{attributes: %{"aspect" => %{"concerns" => concerns}}}),
    do: concerns -- @going_on == []

  def passes_on?(_element), do: false

  @doc "Whether a transaction round a function may undo what it wrote when an exception leaves it."
  @spec undone?(String.t(), Model.t()) :: boolean()
  def undone?(id, model) do
    Enum.any?(Index.interceptors(model.index, id), fn %{from: from} ->
      match?(%Element{attributes: %{"aspect" => %{"concerns" => _}}}, model.by_id[from]) and
        "transaction" in model.by_id[from].attributes["aspect"]["concerns"]
    end)
  end

  # Whether the handler of a region may go on to the end of the function, also
  # by an exception of its own that another one catches, or accesses stored
  # data itself.
  defp going_on([], _nodes, _next, _id, _model), do: fn _region -> false end

  defp going_on(regions, nodes, next, id, model) do
    accesses = Map.get(model.accesses, id, [])
    # A way that answers with an error ends as one that throws. What a function
    # returns to other code is no answer.
    failed =
      for {i, %{"outcome" => "error"} = node} <- nodes,
          node["kind"] == "call" or id in model.answering,
          into: %{},
          do: {i, true}

    ends = for {i, %{"kind" => "return"}} <- nodes, not is_map_key(failed, i), do: i

    back =
      for {from, edges} <- next,
          not is_map_key(failed, from),
          %{"to" => to} <- edges,
          do: {to, from}

    thrown = for r <- regions, i <- r["nodes"] || [], do: {r["handler"], i}
    ways = Enum.group_by(thrown ++ back, &elem(&1, 0), &elem(&1, 1))
    on = Origins.leading(ends, ways)
    # Where an access is not known, it may be there.
    unplaced? = Enum.any?(accesses, &(&1.nodes == []))
    &(unplaced? or is_map_key(on, &1["handler"]))
  end

  defp targets(next), do: Map.new(next, fn {i, edges} -> {i, Enum.map(edges, & &1["to"])} end)

  defp hinders(%{"nodes" => []}, _whole, _lines), do: {"no_code", nil}
  defp hinders(%{"truncated" => true}, _whole, _lines), do: {"size", nil}
  defp hinders(_flow, [{_, handler} | _], lines), do: {"catch", lines[handler]}
  defp hinders(_flow, [], _lines), do: nil

  # The ranges of code whose exceptions a handler catches and may go on from,
  # each with the handler. A `return` ends the function, whatever is caught.
  defp ranges(caught, nodes) do
    lasting =
      for {i, node} <- nodes,
          node["kind"] not in ["initial", "return", "final"],
          into: %{},
          do: {i, true}

    for r <- caught,
        handler = r["handler"],
        do: {for(i <- r["nodes"] || [], i != handler, is_map_key(lasting, i), do: i), handler}
  end

  # The nodes that the flow reaches, each after all that come before it. Nodes
  # that lead back to each other are one block, and so are those of a range:
  # an exception may come at any of them. A block goes by its first node.
  defp in_order(from, next, ranges, lines) do
    steps = Enum.reduce(ranges, targets(next), &tied/2)
    groups = from |> CalleesFirst.order(steps) |> Enum.reverse()
    first = for {[first | _] = group, true} <- groups, i <- group, into: %{}, do: {i, first}

    caught =
      for {range, handler} <- Enum.reverse(ranges), i <- range, into: %{}, do: {i, lines[handler]}

    blocks =
      for {[first | _] = group, true} <- groups, into: %{} do
        why =
          if Enum.all?(group, &is_map_key(caught, &1)),
            do: {"catch", caught[first]},
            else: {"loop", Enum.find_value(group, &lines[&1])}

        {first, {group, why}}
      end

    {Enum.map(groups, fn {[i | _], _} -> i end), blocks, first, joined(next, ranges, first)}
  end

  # The nodes of a range lead to each other, and to the handler.
  defp tied({[first | rest] = range, handler}, steps) do
    range
    |> Enum.zip(rest ++ [first])
    |> Enum.reduce(steps, fn {i, to}, steps -> Map.update(steps, i, [to], &[to | &1]) end)
    |> Map.update!(first, &[handler | &1])
  end

  # The edges between blocks and the other nodes. Which test leads out of a
  # block says nothing of what was before.
  defp joined(next, _ranges, first) when first == %{}, do: next

  defp joined(next, ranges, first) do
    thrown = for {[i | _], handler} <- ranges, do: %{"from" => i, "to" => handler}

    for(
      edge <- Enum.concat([thrown | Map.values(next)]),
      %{"from" => from, "to" => to} = edge,
      from_ = Map.get(first, from, from),
      to_ = Map.get(first, to, to),
      from_ != to_,
      uniq: true,
      do:
        if(is_map_key(first, from),
          do: %{"from" => from_, "to" => to_},
          else: %{edge | "to" => to_}
        )
    )
    |> Enum.group_by(& &1["from"])
  end
end
