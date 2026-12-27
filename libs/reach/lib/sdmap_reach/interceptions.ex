# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapReach.Interceptions do
  @moduledoc """
  What sets off the code that intercepts places (rules 7 and 8 of the
  specification's "Following a chain", read backwards), for every reader
  that asks where code is reached from:

    * code that intercepts a method runs where that is called, with
      `mechanism: proxy` only from calls that pass the proxy;
    * code that intercepts steps of a method runs in that method;
    * code that intercepts a contract with `side: in` runs when the
      contract is entered;
    * code that intercepts a contract with `side: out`, or a client, runs in
      the methods that use the contract, or go through the client;
    * a callback runs in the methods that access the data of its class with
      one of its events.

  `SdmapSdk.Aspect.Index` says where links apply; this says from where a
  chain gets there.
  """

  alias SdmapReach.{Order, Passing}
  alias SdmapSdk.Aspect.Index
  alias SdmapSdk.{Element, Link}

  @uses ~w(reads writes requests publishes)

  @typedoc """
  Which calls of a method lead to code that intercepts it: nil for all, or
  what of the `intercepts` link a call has to pass (`passes?/4`). Links
  that the same calls pass have the same gate.
  """
  @type gate :: Link.t() | nil

  @typedoc "A method or contract that sets code off, by its id, with the gate for its callers."
  @type origin :: {String.t(), gate()}

  @doc """
  What sets off each method that intercepts places, by its id; sorted.
  """
  @spec find(%{String.t() => Element.t()}, [Link.t()]) :: %{String.t() => [origin()]}
  def find(by_id, links) do
    for({code, id, gate, _callees} <- all(by_id, links), do: {code, {id, gate}})
    |> Enum.uniq()
    |> Enum.sort()
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  @typedoc """
  `outer`: by the id of a method, its gates and the code behind each;
  `within`: by the id of a method, the code that runs in it, by the key of the
  method round whose call it runs, or nil; `entered`: by the id of a
  contract, the code that runs when it is entered.
  """
  @type places :: %{
          outer: %{String.t() => %{gate() => [String.t()]}},
          within: %{String.t() => %{(String.t() | nil) => [String.t()]}},
          entered: %{String.t() => [String.t()]}
        }

  @doc "The same as `find/2` gives, by what sets the code off."
  @spec places(%{String.t() => Element.t()}, [Link.t()]) :: places()
  def places(by_id, links) do
    {entered, methods} =
      by_id |> all(links) |> Enum.uniq() |> Enum.sort() |> Enum.split_with(&contract?(by_id, &1))

    {within, outer} = Enum.split_with(methods, &(elem(&1, 2) == nil))

    %{
      outer:
        grouped(outer, &elem(&1, 1), fn of ->
          grouped(of, &elem(&1, 2), &codes/1)
        end),
      within:
        grouped(within, &elem(&1, 1), fn of ->
          for({code, _, _, callees} <- of, callee <- callees, do: {code, callee})
          |> grouped(&elem(&1, 1), &codes/1)
        end),
      entered: grouped(entered, &elem(&1, 1), &codes/1)
    }
  end

  defp grouped(list, key, value),
    do: list |> Enum.group_by(key) |> Map.new(fn {k, of} -> {k, value.(of)} end)

  defp codes(of), do: of |> Enum.map(&elem(&1, 0)) |> Enum.uniq()

  defp contract?(by_id, {_code, id, _gate, _callees}),
    do: SdmapSpec.Contract.concept(by_id[id].type) != nil

  @doc """
  Whether a call that a method of the class `caller_class` makes of one
  of the class `callee_class` may pass a gate, with what
  `SdmapReach.Passing.find/2` knows of the call (`at`).
  """
  @spec passes?(gate(), Passing.at(), String.t() | nil, String.t() | nil) :: boolean()
  def passes?(nil, _at, _caller_class, _callee_class), do: true

  def passes?(gate, at, caller_class, callee_class),
    do: Passing.passes(gate, at, caller_class, callee_class) != :no

  # The code, what sets it off, its gate, and within a method the keys of
  # the methods round whose calls it runs (nil: whatever the method calls).
  defp all(by_id, links) do
    intercepts =
      for %Link{type: "intercepts"} = l <- links,
          match?(%{type: "function"}, by_id[l.from]) and is_map_key(by_id, l.to),
          do: l

    if intercepts == [],
      do: [],
      else: at_methods(intercepts, by_id, links) ++ at_uses(intercepts, by_id, links)
  end

  defp at_methods(intercepts, by_id, links) do
    index = Index.new(by_id, links)
    {steps, whole} = Enum.split_with(intercepts, &Index.at_steps?/1)

    for(l <- whole, origin <- at_place(l, index, by_id), do: origin) ++
      for({l, callees} <- at_steps(steps, by_id), do: {l.from, l.to, nil, callees}) ++
      for l <- steps, Index.execution?(l), origin <- at_place(l, index, by_id), do: origin
  end

  defp at_place(%Link{from: code, to: to, attributes: a} = link, index, by_id) do
    if SdmapSpec.Contract.concept(by_id[to].type) != nil do
      if a["side"] == "in", do: [{code, to, nil, [nil]}], else: []
    else
      for id <- Index.places(index, link),
          not is_map_key(a, "side"),
          match?(%{type: "function"}, by_id[id]),
          do: {code, id, gate(link), [nil]}
    end
  end

  # What decides whether a call passes the link, and nothing else of it.
  defp gate(%Link{attributes: a} = link) do
    proxy = if a["mechanism"] == "proxy", do: %{"mechanism" => "proxy"}, else: %{}

    case a do
      %{"scope" => %{"objects" => objects}} ->
        attributes = Map.put(proxy, "scope", %{"objects" => objects})
        %Link{type: "intercepts", from: link.from, to: link.to, attributes: attributes}

      _ when proxy == %{} ->
        nil

      _ ->
        %Link{type: "intercepts", from: "", to: "", attributes: proxy}
    end
  end

  # Each link to steps of a method, with the keys of the methods round
  # whose calls it runs.
  defp at_steps(links, by_id) do
    for {id, of} <- Enum.group_by(links, & &1.to),
        %{type: "function", attributes: a} <- [by_id[id]],
        at_steps = Index.at_steps(%{intercepts_to: fn _id -> of end}, id),
        {code, callees} <- round(a["control_flow"], at_steps) do
      {%Link{type: "intercepts", from: code, to: id}, callees}
    end
  end

  defp round(flow, at_steps) do
    calls =
      for {key, links} <- Order.round_calls(flow, at_steps), l <- links, do: {l.from, key}

    apart =
      for {_node, links} <- Order.apart(flow, at_steps, MapSet.new(calls, &elem(&1, 1))),
          l <- links,
          do: {l.from, nil}

    (calls ++ apart) |> Enum.uniq() |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  # The code that runs where a method uses a contract.
  defp at_uses(intercepts, by_id, links) do
    access = access(intercepts, by_id, links)

    for %Link{type: type, from: from, to: to} = l <- links,
        type in @uses,
        match?(%{type: "function"}, by_id[from]) and is_map_key(by_id, to),
        {before, later} = Index.lifecycle(access, l),
        %Link{from: code} <- Index.outgoing(access, l) ++ before ++ later,
        do: {code, from, nil, [nil]}
  end

  defp access(intercepts, by_id, links) do
    to = Enum.group_by(intercepts, & &1.to)

    from = fn type ->
      for(%Link{type: ^type} = l <- links, do: l) |> Enum.group_by(& &1.to, & &1.from)
    end

    {represented, mapped} = {from.("represents"), from.("maps")}

    %{
      element: &by_id[&1],
      intercepts_to: &Map.get(to, &1, []),
      represented_by: &Map.get(represented, &1, []),
      mapped_by: &Map.get(mapped, &1, [])
    }
  end
end
