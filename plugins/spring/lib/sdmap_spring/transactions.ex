# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.Transactions do
  @moduledoc """
  In which transactions the methods run.

  A method runs in one if it is transactional and its proxy is passed, or if its
  callers run in one. A transaction round another one decides; `REQUIRES_NEW`
  begins its own.
  """

  alias SdmapReach.CalleesFirst
  alias SdmapSdk.{Aspect, ControlFlow, Link}
  alias SdmapSdk.Aspect.Index
  alias SdmapSpring.Java

  @begins ~r/^(jakarta|javax)\.persistence\.EntityTransaction#begin|TransactionManager#getTransaction\(/
  @templates ~r/^org\.springframework\.transaction\.support\.Transaction(Template|Operations)#/

  @typedoc "The settings of the transactional methods by their ids."
  @type settings :: %{String.t() => map()}

  @type state :: :writes | :reads | :none

  @doc """
  The settings of the transactional methods by their ids: a link of `aspects`
  (`SdmapSpring.Aspects`) to a class stands for its methods.
  """
  @spec settings(Java.t(), [Link.t()]) :: settings()
  def settings(java, aspects) do
    from = Aspect.id(java.artifact, "spring", "transaction")
    index = Index.new(java.by_id, [])

    for %Link{type: "intercepts", from: ^from} = link <- aspects,
        id <- Index.places(index, link),
        into: %{},
        do: {id, link.attributes["transaction"] || %{}}
  end

  @doc "Whether a method with these settings never runs in the transaction of its caller."
  @spec own?(map() | nil) :: boolean()
  def own?(nil), do: false

  def own?(settings),
    do: settings["propagation"] in ~w(requires_new not_supported never)

  @doc """
  For each of the methods `ids`, whether it runs in a transaction that writes
  (`:writes`), in one that only reads (`:reads`), outside of one
  (`:none`), or in several ways: what its callers, and theirs, hand down to
  it, once for each of the three. `links` are those of the map so far.
  """
  @spec states(Java.t(), [Link.t()], settings(), [String.t()]) :: %{String.t() => [state()]}
  def states(java, links, settings, ids) do
    methods = for {_, methods} <- java.methods_of, m <- methods, into: %{}, do: {m.id, m}

    calls =
      for %{type: "calls", from: from, to: to} <- links,
          is_map_key(methods, from) and is_map_key(methods, to),
          do: {from, to}

    callers = Enum.group_by(calls, &elem(&1, 1), &elem(&1, 0))
    # The methods and all that lead to them.
    above =
      for {group, _} <- CalleesFirst.order(ids, callers), id <- group, into: MapSet.new(), do: id

    calls = calls |> Enum.filter(fn {_, to} -> to in above end) |> calls(methods)

    start =
      for id <- above,
          state <- alone(settings[id], is_map_key(callers, id), begins?(methods[id])),
          do: {id, state}

    spread(Enum.sort(start), calls, settings, %{})
  end

  # The state of a method that something outside of the map calls. One that is
  # transactional may always be called from there.
  defp alone(nil, _called?, true), do: [:writes, :none]
  defp alone(nil, true, _begins?), do: []
  defp alone(nil, false, _begins?), do: [:none]
  defp alone(settings, _called?, _begins?), do: within(settings, :none)

  defp begins?(method) do
    Enum.any?(
      ControlFlow.nodes(method.attributes["control_flow"]),
      &(is_binary(&1["method"]) and &1["method"] =~ @begins)
    )
  end

  # What a call of a transactional method makes of the caller's state.
  defp within(%{"propagation" => p}, _outer) when p in ~w(not_supported never), do: [:none]
  defp within(%{"propagation" => "supports"}, outer), do: [outer]

  defp within(%{"propagation" => "requires_new"} = s, _outer),
    do: within(Map.delete(s, "propagation"), :none)

  defp within(%{"read_only" => true}, :none), do: [:reads]
  defp within(_settings, :none), do: [:writes]
  defp within(_settings, outer), do: [outer]

  defp spread([], _calls, _settings, found), do: found

  defp spread([{id, state} | rest], calls, settings, found) do
    known = Map.get(found, id, [])

    if state in known do
      spread(rest, calls, settings, found)
    else
      next =
        for {to, how} <- Map.get(calls, id, []),
            state <- handed(how, settings[to], state),
            do: {to, state}

      spread(next ++ rest, calls, settings, Map.put(found, id, [state | known]))
    end
  end

  defp handed(:template, _settings, _state), do: [:writes]
  defp handed(:unknown, _settings, :writes), do: [:writes, :none]
  defp handed(:proxy, %{} = settings, state), do: within(settings, state)
  defp handed(_how, _settings, state), do: [state]

  # The calls of each method: the called one and how: past its proxy
  # (`:inside`), through it, as a lambda that a `TransactionTemplate` runs, or
  # one that is run at an unknown time.
  defp calls(calls, methods) do
    calls
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {from, called} ->
      nodes = Map.get(methods[from].attributes["control_flow"] || %{}, "nodes", [])
      by_key = nodes |> Enum.with_index() |> Enum.group_by(fn {n, _} -> n["method"] end)

      users =
        for %{"kind" => "call", "from" => values} = n <- Enum.reverse(nodes),
            %{"node" => at} <- values,
            into: %{},
            do: {at, n}

      {from, for(to <- called, do: {to, how(by_key[methods[to].key], users)})}
    end)
  end

  defp how(nil, _users), do: :proxy
  defp how([{%{"lambda" => true} = node, at} | _], users), do: lambda(node, users[at] || %{})

  defp how(nodes, _users),
    do:
      if(Enum.all?(nodes, fn {n, _} -> n["on"] == %{"this" => true} end),
        do: :inside,
        else: :proxy
      )

  defp lambda(node, user) do
    cond do
      (user["method"] || "") =~ @templates -> :template
      node["kept"] || user["parallel"] -> :unknown
      true -> :inside
    end
  end
end
