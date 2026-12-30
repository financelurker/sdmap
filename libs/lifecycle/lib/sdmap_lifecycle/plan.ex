# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapLifecycle.Plan do
  @moduledoc """
  The code of a function as the evaluation walks it: which function each call
  runs, and in which order the nodes come. `hinders` says why the values
  cannot be followed from the beginning to the end, and where:

    * `loop`, `catch`: the code repeats steps, or goes on after an exception. A
      handler that always ends with an exception itself does not count: where
      the function gets to its end, nothing was caught;
    * `size`: the map does not have all of the code;
    * `no_code`: it has none.
  """

  alias SdmapLifecycle.Model
  alias SdmapReach.{CallTargets, Origins, Passing}
  alias SdmapSdk.Aspect.Index
  alias SdmapSdk.Element

  @enforce_keys [
    :id,
    :class,
    :nodes,
    :next,
    :then,
    :order,
    :calls,
    :rest,
    :hinders,
    :handled,
    :undoes?
  ]
  defstruct @enforce_keys

  @typedoc """
  What a call runs: one function, or whatever the step leads to
  (`SdmapReach.CallTargets.steps/4`), with the reason: `dispatch` where the
  map does not tell which function runs, `calls` where code round it may keep
  it from running or catch its exceptions. `handled` are the steps, with their
  lines, that run only after an exception which the function throws on.
  `undoes?` says whether code calls something there, which may undo what was
  written, such as by a rollback.
  """
  @type call :: {:one | String.t(), String.t() | {:reading, String.t()} | tuple()}

  @type t :: %__MODULE__{
          id: String.t(),
          class: String.t(),
          nodes: [{non_neg_integer(), map()}],
          next: %{non_neg_integer() => [map()]},
          then: %{non_neg_integer() => [non_neg_integer()]},
          order: [non_neg_integer()],
          calls: %{non_neg_integer() => call()},
          rest: [String.t() | tuple()],
          hinders: {String.t(), non_neg_integer() | nil} | nil,
          handled: [{String.t() | tuple(), non_neg_integer() | nil}],
          undoes?: boolean()
        }

  # Interceptors of a framework that go on to what they intercept, or
  # reject the call before.
  @going_on ~w(audit lifecycle observability rate_limit security transaction validation)

  @spec new(Element.t(), Model.t()) :: t()
  def new(%Element{id: id} = function, model) do
    flow = function.attributes["control_flow"] || %{"nodes" => [], "edges" => []}
    nodes = Enum.with_index(flow["nodes"], &{&2, &1})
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
    {order, loop} = in_order(next)
    regions = flow["regions"] || []
    {caught, thrown_on} = Enum.split_with(regions, going_on(regions, nodes, next, id, model))
    lines = Map.new(nodes, fn {i, node} -> {i, node["line"]} end)
    handling = thrown_on |> Enum.map(& &1["handler"]) |> Origins.leading(then)

    %__MODULE__{
      id: id,
      class: function.key |> String.split("#") |> hd(),
      nodes: nodes,
      next: next,
      then: then,
      order: order,
      calls: Map.new(called, fn {i, _step, call} -> {i, call} end),
      rest: Enum.reject(steps, &(&1 in used)) ++ round,
      hinders: hinders(Map.put(flow, "regions", caught), loop),
      handled: for({i, step, _} <- called, is_map_key(handling, i), do: {step, lines[i]}),
      undoes?: Enum.any?(nodes, fn {i, node} -> is_map_key(handling, i) and calls?(node) end)
    }
  end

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

  # Whether the handler of a region may go on to the end of the function, or
  # accesses stored data itself.
  defp going_on([], _nodes, _next, _id, _model), do: fn _region -> false end

  defp going_on(_regions, nodes, next, id, model) do
    accesses = Map.get(model.accesses, id, [])
    ends = for {i, %{"kind" => "return"}} <- nodes, do: i
    back = for {from, edges} <- next, %{"to" => to} <- edges, do: {to, from}
    ways = Enum.group_by(back, &elem(&1, 0), &elem(&1, 1))
    on = Origins.leading(Enum.flat_map(accesses, & &1.nodes) ++ ends, ways)
    # Where an access is not known, it may be there.
    unplaced? = Enum.any?(accesses, &(&1.nodes == []))
    &(unplaced? or is_map_key(on, &1["handler"]))
  end

  defp targets(next), do: Map.new(next, fn {i, edges} -> {i, Enum.map(edges, & &1["to"])} end)

  defp hinders(%{"nodes" => []}, _loop), do: {"no_code", nil}
  defp hinders(%{"truncated" => true}, _loop), do: {"size", nil}

  defp hinders(%{"regions" => [region | _], "nodes" => nodes}, _loop),
    do: {"catch", Enum.at(nodes, region["handler"])["line"]}

  defp hinders(_flow, nil), do: nil
  defp hinders(flow, loop), do: {"loop", Enum.at(flow["nodes"], loop)["line"]}

  # The nodes that the flow reaches, each after all that come before it, and
  # one to which it comes back, or nil.
  defp in_order(next) do
    {_seen, order, loop} = visit(0, next, {%{}, [], nil})
    {order, loop}
  end

  defp visit(node, next, {seen, order, loop}) do
    case seen do
      %{^node => :done} ->
        {seen, order, loop}

      %{^node => :open} ->
        {seen, order, loop || node}

      _ ->
        {seen, order, loop} =
          for %{"to" => to} <- Map.get(next, node, []),
              reduce: {Map.put(seen, node, :open), order, loop} do
            acc -> visit(to, next, acc)
          end

        {Map.put(seen, node, :done), [node | order], loop}
    end
  end
end
