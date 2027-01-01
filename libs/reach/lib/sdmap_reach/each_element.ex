# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapReach.EachElement do
  @moduledoc """
  What a method does for each element of a chain, such as the lambda of
  `orders.forEach(o -> send(o))`: read from its steps `chain` (see the
  specification's data model), which say so in the same words for every
  technology.

  A lambda that an operator runs for its elements stands within `t:round/0`s, the
  outermost first. All of these steps take one element as far as it gets before the next
  one comes, so several lambdas of a chain share a round. One that has to see all
  elements first, such as a sort, ends it.

  Everything here is a pure function of the steps and nodes, each of which is looked at once.
  """

  alias SdmapReach.Order
  alias SdmapSdk.{ClassName, Link}

  # The operators that run what they get once for each element that gets there.
  @for_each ~w(call_and_wait call_and_wait_at_once call_and_wait_for_many call_and_wait_in_order
               also_each check_all check_any check_none collect_map expand for_each group_by
               keep_if remove_if transform)
  # Not all elements get past these, and these may leave the rest alone.
  @selects ~w(drop_duplicates keep_if skip_first)
  @stops ~w(check_all check_any check_none take_any take_first)
  @gathers ~w(sort sort_by)
  # These run what they get once, and only if no element gets there.
  @if_none ~w(if_none if_none_instead)

  @typedoc """
  What surrounds a lambda, with a number that is its own within the method: a round for
  each `element` (its type, if known) of several, which `stops?` if the chain may leave
  the rest alone, and runs the lambdas for several elements `beside?` each other; or what
  only runs if there is an element (`:present`), if the element gets there (`:kept`), or
  if none does (`:absent`).
  """
  @type round ::
          {id :: term(),
           %{element: String.t() | nil, stops?: boolean(), beside?: boolean()}
           | :present
           | :kept
           | :absent}

  @typedoc """
  The chains of a method: by each of their nodes the number of its chain, the rounds of
  each node that runs a lambda, and the lambdas of chains that the method reads to their end.
  """
  @type t :: %{
          chains: %{non_neg_integer() => non_neg_integer()},
          rounds: %{non_neg_integer() => [round()]},
          read: MapSet.t(non_neg_integer())
        }

  @doc """
  Reads the `attributes` of a method; `nil` if it has no chain.

      iex> nodes = [%{"kind" => "initial"}, %{"kind" => "call", "lambda" => true, "method" => "a"}, %{"kind" => "call"}]
      iex> chain = %{"kind" => "chain", "nodes" => [1, 2], "elements" => "many", "type" => "com.x.Order",
      ...>   "operators" => [%{"node" => 2, "nodes" => [1], "does" => "for_each", "elements" => "none"}]}
      iex> read = SdmapReach.EachElement.read(%{"control_flow" => %{"nodes" => nodes}, "steps" => [chain]})
      iex> SdmapReach.EachElement.words(read, [1])
      ["for each Order"]
  """
  @spec read(map()) :: t() | nil
  def read(%{"steps" => steps, "control_flow" => %{"nodes" => nodes}}) do
    case for(%{"kind" => "chain"} = chain <- steps, do: chain) do
      [] -> nil
      chains -> chains(Enum.with_index(chains), List.to_tuple(nodes))
    end
  end

  def read(_attributes), do: nil

  defp chains(chains, nodes) do
    lambdas =
      for {chain, n} <- chains, {i, rounds} <- lambdas(chain, n, nodes), do: {i, rounds, chain}

    # A lambda of a chain that another call reads later stands at that call.
    later = for {i, rounds, _} <- lambdas, at = elem(nodes, i)["runs"], do: {at, rounds}

    %{
      chains: for({chain, n} <- chains, i <- chain["nodes"], into: %{}, do: {i, n}),
      rounds:
        Map.merge(Map.new(Enum.reverse(later)), Map.new(lambdas, fn {i, at, _} -> {i, at} end)),
      read: for({i, [_ | _], chain} <- lambdas, read?(chain), into: MapSet.new(), do: i)
    }
  end

  # One that ends in elements is only read if someone goes on with these. Only a chain that
  # runs later also leaves a single one to others.
  defp read?(%{"operators" => operators} = chain) do
    case List.last(operators)["elements"] do
      "many" -> false
      one when one in ["optional", "one"] -> chain["later"] != true
      _ -> true
    end
  end

  # The lambdas of a chain, each with its rounds: none for what runs otherwise.
  defp lambdas(%{"operators" => operators} = chain, n, nodes) do
    beside? = Enum.any?(operators, &(elem(nodes, &1["node"])["parallel"] == true))

    parts =
      Enum.chunk_while(
        operators,
        [],
        &if(&1["does"] in @gathers,
          do: {:cont, Enum.reverse([&1 | &2]), []},
          else: {:cont, [&1 | &2]}
        ),
        &{:cont, Enum.reverse(&1), []}
      )

    {found, _from} =
      parts
      |> Enum.with_index()
      |> Enum.flat_map_reduce(Map.take(chain, ["elements", "type"]), fn {part, k}, from ->
        stops? = Enum.any?(part, &(&1["does"] in @stops))
        round = &round({n, k, &1}, &2, %{stops?: stops?, beside?: beside?})

        {found, {_rounds, from, _depth}} =
          Enum.flat_map_reduce(
            part,
            {List.wrap(round.(0, from)), from, 1},
            &operator(&1, &2, round, nodes)
          )

        {found, from}
      end)

    # A call that does two things runs each of its lambdas at another time.
    calls = Enum.map(operators, & &1["node"])
    twice = calls -- Enum.uniq(calls)
    Enum.reject(found, fn {i, _rounds} -> i in twice end)
  end

  defp operator(%{"does" => does} = operator, {rounds, from, depth}, round, nodes)
       when does in @if_none do
    {id, _what} = round.(depth, %{"elements" => "many"})

    {found(operator, [{{id, :none}, :absent}], nodes),
     after_it(operator, rounds, from, depth, round)}
  end

  defp operator(%{"does" => does} = operator, {rounds, from, depth}, round, nodes),
    do:
      {found(operator, if(does in @for_each, do: rounds, else: []), nodes),
       after_it(operator, rounds, from, depth, round)}

  # What the map has no word for may leave out elements.
  defp operator(operator, {rounds, from, depth}, round, nodes),
    do: {found(operator, [], nodes), after_it(operator, rounds, from, depth, round)}

  defp found(operator, rounds, nodes) do
    case for(i <- operator["nodes"] || [], elem(nodes, i)["lambda"] == true, do: i) do
      [] -> []
      # The code of a lambda stands where it is made or where it runs.
      lambdas -> for i <- lambdas ++ [operator["node"]], do: {i, Enum.reverse(rounds)}
    end
  end

  defp after_it(operator, rounds, from, depth, round) do
    to = %{"elements" => operator["elements"], "type" => operator["type"]}

    cond do
      operator["does"] == "expand" and to["elements"] == "many" ->
        {[round.(depth, to) | rounds], to, depth + 1}

      # What goes on may be something else from then on.
      to["elements"] != from["elements"] or operator["does"] in @if_none ->
        {List.wrap(round.(depth, to)), to, depth + 1}

      operator["does"] in @selects or operator["does"] == nil ->
        {[{elem_id(round.(depth, to)), :kept} | rounds], to, depth + 1}

      true ->
        {rounds, to, depth}
    end
  end

  defp elem_id({id, _what}), do: id
  defp elem_id(nil), do: nil

  defp round(id, %{"elements" => "many"} = from, how),
    do: {id, Map.put(how, :element, from["type"])}

  defp round(id, %{"elements" => "optional"}, _how), do: {id, :present}
  defp round(_id, _from, _how), do: nil

  @doc """
  The words for when what `nodes` run runs, as far as that is for elements: those of its
  rounds, the outermost first. `[]` if it is not. With `surely?`, there is an element.
  """
  @spec words(t() | nil, [non_neg_integer()], boolean()) :: [String.t()]
  def words(read, nodes, surely? \\ false)
  def words(nil, _nodes, _surely?), do: []

  def words(read, nodes, surely?) do
    case rounds(read, nodes) do
      [{_, %{}} = round] when surely? and length(nodes) == 1 ->
        [text(elem(round, 1)) <> ", at least once"]

      rounds ->
        for {_, what} <- rounds, do: text(what)
    end
  end

  @doc "The rounds of the first of `nodes`, the outermost first; `[]` if one of them has none."
  @spec rounds(t() | nil, [non_neg_integer()]) :: [round()]
  def rounds(nil, _nodes), do: []

  def rounds(read, nodes) do
    case for(i <- nodes, do: Map.get(read.rounds, i, [])) do
      [rounds | others] -> if [] in others, do: [], else: rounds
      [] -> []
    end
  end

  @doc "A round in words, such as `for each Order`."
  @spec text(map() | :present | :kept | :absent) :: String.t()
  def text(:present), do: "if present"
  def text(:absent), do: "if none"
  def text(:kept), do: "if kept"

  def text(%{element: element, stops?: stops?, beside?: beside?}) do
    "for each #{if element in [nil, "…"], do: "element", else: ClassName.short(element)}" <>
      if(stops?, do: ", may stop early", else: "") <>
      if(beside?, do: ", several at once", else: "")
  end

  @doc """
  The links of a method to what runs for elements only: whether it does is no
  more open than for the body of a loop, although the link says that it is (`runs:
  possible`). `keys` has the keys of the methods by their ids.
  """
  @spec settled(map(), [Link.t()], %{String.t() => String.t()}) :: [Link.t()]
  def settled(attributes, links, keys) do
    open =
      for %Link{attributes: %{"runs" => "possible"} = a} = l <- links,
          l.type == "calls" or is_list(a["nodes"]),
          not Enum.any?(~w(handed heuristic choices), &is_map_key(a, &1)),
          do: l

    case open != [] && read(attributes) do
      %{read: read} ->
        nodes = List.to_tuple(attributes["control_flow"]["nodes"])
        calls = Order.calls_and_creates(attributes["control_flow"])
        at = &if(&1.type == "calls", do: calls[keys[&1.to]], else: &1.attributes["nodes"])
        only? = &(&1 in read and not is_map_key(elem(nodes, &1), "handed"))
        for l <- open, [_ | _] = at <- [at.(l)], Enum.all?(at, only?), do: l

      _ ->
        []
    end
  end
end
