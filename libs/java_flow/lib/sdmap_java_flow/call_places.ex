# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaFlow.CallPlaces do
  @moduledoc """
  Where a call that the bytecode names stands in the code of its method: the
  node of the method's `control_flow`, looked up instead of searched.

  A call site (`t:SdmapJavaArchive.Addresses.site/0` and the like) says
  which method it calls and how many calls of the same one come before it.
  A node names the method where it is declared, and as `receiver` the class
  that it is called on, which is the one that the bytecode has.
  """

  alias SdmapJavaArchive.Conditional
  alias SdmapSdk.{Element, Link}

  @typedoc "A method as the bytecode names it: class, name and descriptor."
  @type call :: {String.t(), String.t(), String.t()}

  @typedoc """
  The nodes of a method by what they call, and whether they are lambdas or
  method references, each with its number, in the order of the code.
  """
  @type t :: %{{call(), boolean()} => tuple()}

  @typedoc """
  A call site. One without `occurrence` is the first lambda of its method,
  unless it says otherwise.
  """
  @type site :: %{
          :call => call(),
          optional(:occurrence) => non_neg_integer(),
          optional(:lambda) => boolean(),
          optional(atom()) => term()
        }

  @doc "The calls of a method."
  @spec read(Element.t()) :: t()
  def read(method), do: method |> known() |> elem(0)

  @doc """
  The nodes of the lambdas of a method that may not run
  (`SdmapJavaArchive.Conditional`), and of the calls of the JDK that get one:
  `orders.forEach(this::store)` hands `store` what it does. A call of a library
  has effects of its own: `jdbc.query(sql, mapper)` reads also without a row.
  """
  @spec conditional(Element.t()) :: MapSet.t(non_neg_integer())
  def conditional(method), do: method |> known() |> elem(1)

  # Whether a node shows that it calls a method of the source: a dispatched
  # one, or one of the method's own object. Others count as outside it.
  defp inside?(node), do: node["dispatch"] == true or node["this"] == true

  # What is known of the method last asked for is kept in the process: who asks
  # for one call mostly asks for the others next.
  defp known(%Element{attributes: %{"control_flow" => %{"nodes" => nodes} = flow}})
       when is_list(nodes) do
    case Process.get(__MODULE__) do
      {^nodes, known} ->
        known

      _ ->
        known = {index(nodes), with_calls(Conditional.lambdas(flow, &inside?/1), nodes)}
        Process.put(__MODULE__, {nodes, known})
        known
    end
  end

  defp known(_method), do: {%{}, MapSet.new()}

  defp with_calls(lambdas, nodes) do
    if MapSet.size(lambdas) == 0 do
      lambdas
    else
      for {%{"from" => from, "method" => "java." <> _}, i} <- Enum.with_index(nodes),
          %{"node" => n} <- List.wrap(from),
          n in lambdas,
          into: lambdas,
          do: i
    end
  end

  defp index(nodes) do
    calls =
      for {%{"kind" => kind, "method" => key} = node, at} <- Enum.with_index(nodes),
          kind in ["call", "create"] and is_binary(key),
          do: {{named(node, key), is_map_key(node, "lambda")}, {at, node}}

    calls
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {call, nodes} -> {call, List.to_tuple(nodes)} end)
  end

  defp named(node, key) do
    [owner, signature] = String.split(key, "#", parts: 2)
    [name, arguments] = String.split(signature, "(", parts: 2)
    {node["receiver"] || owner, name, "(" <> arguments}
  end

  @doc "The node of a call site with its number, or `nil`."
  @spec node(t(), site()) :: {non_neg_integer(), map()} | nil
  def node(places, %{call: call} = site) do
    occurrence = site[:occurrence]
    nodes = Map.get(places, {call, Map.get(site, :lambda, occurrence == nil)}, {})
    n = occurrence || 0
    if n < tuple_size(nodes), do: elem(nodes, n)
  end

  @doc """
  The node with its number, or `nil`, of each of `sites`: all sites of `method`, in the order
  of the code, that call one of several methods, or all that refer to one. Where the object is
  known to be of a class of the source, the node names the method of that class and not the one
  that the bytecode has: `one?` tells for a class and a method name whether it may be one of
  them. If it is not clear which node is which site, such a node is none of them.
  """
  @spec nodes(Element.t(), [site()], (String.t(), String.t() -> boolean())) ::
          [{site(), {non_neg_integer(), map()} | nil}]
  def nodes(method, sites, one?) do
    places = read(method)
    lambda? = match?([%{lambda: true} | _], sites)

    found =
      for {{{owner, name, _}, ^lambda?}, nodes} <- places,
          one?.(owner, name),
          node <- Tuple.to_list(nodes),
          do: node

    if length(found) == length(sites),
      do: Enum.zip(sites, Enum.sort_by(found, &elem(&1, 0))),
      else: for(site <- sites, do: {site, node(places, site)})
  end

  @doc "The place of a call site, or `{nil, nil}`."
  @spec place(t(), site()) :: Link.place()
  def place(places, site) do
    case node(places, site) do
      nil -> {nil, nil}
      node -> at(node)
    end
  end

  @doc """
  The places of all calls of a method, or of all methods of a class with a
  name, lambdas and method references included, in the order of the code.
  """
  @spec all(t(), call() | {String.t(), String.t()}) :: [Link.place()]
  def all(places, call) do
    found =
      case call do
        {_, _, _} -> for lambda? <- [false, true], do: Map.get(places, {call, lambda?}, {})
        {class, name} -> for {{{^class, ^name, _}, _}, nodes} <- places, do: nodes
      end

    found |> Enum.flat_map(&Tuple.to_list/1) |> Enum.sort_by(&elem(&1, 0)) |> Enum.map(&at/1)
  end

  defp at({at, %{"line" => line}}) when is_integer(line) and line > 0, do: {line, at}
  defp at({at, _node}), do: {nil, at}
end
