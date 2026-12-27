# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapLifecycle.Plan do
  @moduledoc """
  The code of a function as the evaluation walks it: which function each call
  runs, and in which order the nodes come. `hinders` says why the values
  cannot be followed from the beginning to the end, and where:

    * `loop`, `catch`: the code repeats steps, or goes on after an exception;
    * `size`: the map does not have all of the code;
    * `no_code`: it has none.
  """

  alias SdmapLifecycle.Model
  alias SdmapReach.Passing
  alias SdmapSdk.Aspect.Index
  alias SdmapSdk.Element

  @enforce_keys [:id, :class, :nodes, :next, :order, :calls, :rest, :hinders]
  defstruct @enforce_keys

  @typedoc """
  What a call runs: one function, or whatever the step leads to
  (`SdmapReach.CallTargets.steps/4`), where it runs one of several or
  may not run it.
  """
  @type call :: {:one, String.t()} | {:any, String.t() | tuple()}

  @type t :: %__MODULE__{
          id: String.t(),
          class: String.t(),
          nodes: [{non_neg_integer(), map()}],
          next: %{non_neg_integer() => [map()]},
          order: [non_neg_integer()],
          calls: %{non_neg_integer() => call()},
          rest: [String.t() | tuple()],
          hinders: {String.t(), non_neg_integer() | nil} | nil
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

    calls =
      for {i, %{"method" => key} = node} <- nodes,
          node["lambda"] != true,
          to = callees[key],
          step = by_called[to],
          into: %{},
          do: {i, call(step, to, function, model)}

    used =
      for {i, %{"method" => key}} <- nodes,
          is_map_key(calls, i),
          into: MapSet.new(),
          do: by_called[callees[key]]

    {order, loop} = in_order(next)

    %__MODULE__{
      id: id,
      class: function.key |> String.split("#") |> hd(),
      nodes: nodes,
      next: next,
      order: order,
      calls: calls,
      rest: Enum.reject(steps, &(&1 in used)),
      hinders: hinders(flow, loop)
    }
  end

  defp called(step) when is_binary(step), do: step
  defp called(step) when is_binary(elem(step, 0)), do: elem(step, 0)
  defp called(_step), do: nil

  defp call(step, to, function, model) do
    runs =
      if step == to,
        do: [to],
        else: for(id <- Map.get(model.steps, step, []), is_binary(id), do: id)

    case runs do
      [one] -> if goes_on?(function, to, one, model), do: {:one, one}, else: {:any, step}
      _ -> {:any, step}
    end
  end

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
