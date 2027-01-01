# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapReach.Surely do
  @moduledoc """
  Which nodes of a method's `control_flow` run whenever the method ends
  normally, and which only under a condition of the code: in a branch, in a
  loop that may run no time, after an early `return`, in a handler, or behind
  a call in a `try` whose exception the code catches and goes on after
  (`SdmapReach.Skipped`).

  A way that ends in an exception or ends the program does not count, so a check
  that only throws is no condition of what comes after it. A loop without an end
  counts as left where it begins again. A method that never ends normally has the
  ways to its exceptions instead.

  `SdmapReach.EveryWay` asks whether something is done for sure, such as an object
  saved: there a call whose exception the code catches does not count. Here it does, as
  the code surely makes it.

  `read/1` goes over the nodes and edges a fixed number of times. After that,
  `always?/2` is a lookup for one node. For several, such as the calls of one
  method in both branches of an `if`, it follows the ways between the closest
  nodes round them that always run, once for all nodes that stand in the same
  straight pieces of code.
  """

  alias SdmapReach.{EachElement, Order, Origins, Skipped}
  alias SdmapSdk.Aspect.Index
  alias SdmapSdk.{Element, Link}

  @type node_id :: non_neg_integer()

  @typedoc "An edge with its guard."
  @type edge :: {node_id(), node_id(), String.t() | nil}

  @typedoc """
  A flow, read once for all questions about it: the nodes that `always` run, in
  order, the closest of them before each node (`behind`), the first node
  of the straight piece of code that each is in (`pieces`), and what comes `next`.
  """
  @opaque t :: %{
            always: %{node_id() => non_neg_integer()},
            behind: %{node_id() => node_id()},
            pieces: %{node_id() => node_id()},
            next: %{node_id() => [node_id()]}
          }

  @doc "Reads a `control_flow`; `nil` if it is missing, was cut or has no way through it."
  @spec read(map() | nil) :: t() | nil
  def read(%{"truncated" => true}), do: nil

  def read(%{"nodes" => [_ | _] = nodes, "edges" => edges} = flow) when is_list(edges) do
    final = Enum.find_index(nodes, &(&1["kind"] == "final"))
    {_all, edges} = edges(flow)
    caught = for {i, handler, _exception} <- Skipped.caught(flow), do: {i, handler, nil}

    Enum.find_value([[], exits(nodes, edges)], fn exits ->
      next = next(exits ++ caught ++ edges)
      path = way([[0]], [], final, next, %{0 => true})
      read = path && found(path, next)
      # A method that never ends normally does not get to its final node.
      if read && exits != [], do: %{read | behind: Map.delete(read.behind, final)}, else: read
    end)
  end

  def read(_flow), do: nil

  @doc """
  Whether one of `nodes` runs on every way of the method to its end; `nil` if the
  flow says nothing of it.
  """
  @spec always?(t() | nil, [node_id()]) :: boolean() | nil
  def always?(nil, _nodes), do: nil
  def always?(_read, []), do: nil

  def always?(read, nodes) do
    known = Enum.filter(nodes, &is_map_key(read.behind, &1))

    if known != [] do
      Enum.any?(known, &is_map_key(read.always, &1)) or
        known |> Enum.group_by(&read.behind[&1]) |> Enum.any?(&cuts?(&1, read))
    end
  end

  @doc """
  Which of several lists of nodes `always?/2` says do not always run. Lists in the
  same pieces of code have one answer.
  """
  @spec conditional(t() | nil, [{key, [node_id()]}]) :: [key] when key: term()
  def conditional(nil, _lists), do: []

  def conditional(read, lists) do
    {conditional, _known} =
      Enum.flat_map_reduce(lists, %{}, fn {key, nodes}, known ->
        at = nodes |> Enum.map(&Map.get(read.pieces, &1, &1)) |> Enum.uniq()
        known = Map.put_new_lazy(known, at, fn -> always?(read, nodes) end)
        {if(known[at] == false, do: [key], else: []), known}
      end)

    conditional
  end

  @typedoc """
  Links by their type and ends, with `:each` for a call of code that runs for the elements
  of a chain only (`SdmapReach.EachElement`).
  """
  @type links :: %{{String.t(), String.t(), String.t()} => true | :each}

  @doc """
  The `links` that the code of a method follows only under a condition: calls, uses
  of contracts, and what intercepts one of its steps. Of a link whose place in the code
  the map does not know, it says nothing. `keys` has the keys of the methods by their ids,
  if `elements` are not all of them.
  """
  @spec conditional_links([Element.t()], [Link.t()], %{String.t() => String.t()} | nil) :: links()
  def conditional_links(elements, links, keys \\ nil) do
    keys =
      keys || for %{type: "function", id: id, key: key} <- elements, into: %{}, do: {id, key}

    at = Enum.group_by(links, &if(at_step?(&1), do: &1.to, else: &1.from))

    for %{type: "function", id: id, attributes: %{"control_flow" => _} = attributes} <- elements,
        links = at[id],
        links != nil,
        found <- conditional_in(attributes, links, keys),
        into: %{},
        do: found
  end

  defp conditional_in(%{"control_flow" => flow} = attributes, links, keys) do
    only_if =
      with true <- branches?(flow),
           [_ | _] = lists <-
             for({l, [_ | _] = at} <- at_nodes(flow, links, keys), do: {key(l), at}) do
        for key <- conditional(read(flow), lists), do: {key, true}
      else
        _ -> []
      end

    only_if ++ for(l <- EachElement.settled(attributes, links, keys), do: {key(l), :each})
  end

  @doc """
  The nodes of a method at which its code follows each of these `links`, none where the map
  does not know the place. `keys` has the keys of the methods by their ids.
  """
  @spec places(Element.t(), [Link.t()], %{String.t() => String.t()}) :: %{Link.t() => [node_id()]}
  def places(method, links, keys),
    do: method.attributes["control_flow"] |> at_nodes(links, keys) |> Map.new()

  defp at_nodes(flow, links, keys) do
    calls = Order.calls_and_creates(flow)
    lines = Order.lines(flow)
    for l <- links, do: {l, nodes(l, keys, calls, lines)}
  end

  # False only for code in one row, all of which always runs: most methods, which need
  # no more reading. The edges come in the order of the nodes.
  defp branches?(%{"edges" => edges} = flow) when is_list(edges),
    do: flow["regions"] not in [nil, []] or not in_a_row?(edges, -1)

  defp branches?(_flow), do: false

  defp in_a_row?([%{"from" => from} | rest], last) when from > last, do: in_a_row?(rest, from)
  defp in_a_row?(edges, _last), do: edges == []

  @doc "`links` as `conditional?/2` takes them."
  @spec links([{Link.t(), true | :each}]) :: links()
  def links(links), do: Map.new(links, fn {link, mark} -> {key(link), mark} end)

  @doc "Whether the code follows a link only under a condition (`conditional_links/2`)."
  @spec conditional?(links(), Link.t()) :: boolean()
  def conditional?(conditional, link), do: mark(conditional, link) != nil

  @doc "What `t:links/0` says of a link; `nil` if it runs whenever its method does."
  @spec mark(links(), Link.t()) :: true | :each | nil
  def mark(conditional, link), do: conditional[key(link)]

  @doc "What `conditional` says of the first of each two links, for the second."
  @spec alike(links(), [{Link.t(), Link.t()}]) :: links()
  def alike(conditional, links) do
    for {link, other} <- links,
        mark = mark(conditional, link),
        into: %{},
        do: {key(other), mark}
  end

  @doc """
  The link as a reader takes it that says when a step runs: that code runs only for the
  elements of a chain is a condition in the code, as for the body of a loop, and leaves
  nothing else open.
  """
  @spec settled(links(), Link.t()) :: Link.t()
  def settled(conditional, %Link{attributes: %{"runs" => "possible"}} = link) do
    if mark(conditional, link) == :each,
      do: %{link | attributes: Map.put(link.attributes, "runs", "conditional")},
      else: link
  end

  def settled(_conditional, link), do: link

  defp key(link), do: {link.type, link.from, link.to}

  defp at_step?(%{type: "intercepts"} = link), do: Index.at_steps?(link)
  defp at_step?(_link), do: false

  defp nodes(%{type: "calls", to: to}, keys, calls, _lines), do: Map.get(calls, keys[to], [])

  defp nodes(%{type: "intercepts", attributes: %{"scope" => %{"nodes" => nodes}}}, _, _, _),
    do: nodes

  defp nodes(link, _keys, _calls, lines), do: lines |> Order.uses(link) |> Enum.concat()

  @doc """
  All edges of a flow, and those on which it goes on without an exception: with the ways
  out of loops without an end.
  """
  @spec edges(map()) :: {[edge()], [edge()]}
  def edges(%{"nodes" => nodes, "edges" => edges}) do
    n = length(nodes)

    all =
      for %{"from" => f, "to" => t} = e <- edges,
          is_integer(f) and is_integer(t) and f in 0..(n - 1) and t in 0..(n - 1),
          do: {f, t, e["guard"]}

    {all, all |> going_on(nodes) |> endless(nodes)}
  end

  @doc """
  An edge from each node where the flow does not go on to the final node, so that a
  throw leaves the method like a return.
  """
  @spec exits([map()], [edge()]) :: [edge()]
  def exits(nodes, edges) do
    from = MapSet.new(edges, &elem(&1, 0))

    case Enum.find_index(nodes, &(is_map(&1) and &1["kind"] == "final")) do
      nil ->
        []

      final ->
        for {%{"kind" => kind}, i} <- Enum.with_index(nodes),
            kind in ["throw", "call"],
            not MapSet.member?(from, i),
            do: {i, final, nil}
    end
  end

  # The edges where the flow goes on. The others leave a `throw` for a
  # handler, or a call that ends the program for the final node, to which
  # else only returns lead.
  defp going_on(edges, nodes) do
    kinds = nodes |> Enum.map(& &1["kind"]) |> List.to_tuple()
    returns? = Enum.any?(edges, fn {from, _to, _guard} -> elem(kinds, from) == "return" end)

    Enum.reject(edges, fn {from, to, _guard} ->
      elem(kinds, from) == "throw" or
        (returns? and elem(kinds, from) == "call" and elem(kinds, to) == "final")
    end)
  end

  # A loop without an end is left where it begins again: each of its edges
  # back also leads to the final node, those of outer loops first.
  defp endless(edges, nodes) do
    case Enum.find_index(nodes, &(&1["kind"] == "final")) do
      nil -> edges
      final -> endless(edges, final, for({f, t, guard} <- edges, t <= f, do: {t, f, guard}))
    end
  end

  defp endless(edges, _final, []), do: edges

  defp endless(edges, final, back) do
    pred = Enum.group_by(edges, &elem(&1, 1), &elem(&1, 0))

    {added, _seen} =
      back
      |> Enum.sort()
      |> Enum.chunk_by(&elem(&1, 0))
      |> Enum.reduce({[], Origins.leading([final], pred)}, fn loop, {added, seen} ->
        out = for {_t, f, guard} <- loop, not is_map_key(seen, f), do: {f, final, guard}
        from = Enum.map(out, &elem(&1, 0))
        {out ++ added, Origins.leading(from, pred, seen)}
      end)

    edges ++ added
  end

  # Whether each way from `from`, which always runs, to the next such node passes one
  # of several nodes between them.
  defp cuts?({_from, [_]}, _read), do: false

  defp cuts?({from, nodes}, read) do
    not around?(read.next[from], read, read.always[from], Map.new(nodes, &{&1, true}))
  end

  defp around?([], _read, _from, _seen), do: false

  defp around?([x | rest], read, from, seen) do
    case read.always do
      _ when is_map_key(seen, x) ->
        around?(rest, read, from, seen)

      %{^x => place} ->
        # A way back comes to `from` again.
        place > from or around?(rest, read, from, seen)

      _ ->
        around?(Map.get(read.next, x, []) ++ rest, read, from, Map.put(seen, x, true))
    end
  end

  # The nodes that always run are those on one way (`path`) through the flow that no
  # other way leads past: from the nodes before one of them, none comes to a node of
  # the path behind it.
  defp found(path, next) do
    places = path |> Enum.with_index() |> Map.new()

    {always, order, _far, _seen} =
      for {node, i} <- Enum.with_index(path), reduce: {[], [], 0, %{}} do
        {always, order, far, seen} ->
          always = if far <= i, do: [node | always], else: always
          order = [{node, hd(always)} | order]
          past(Map.get(next, node, []), always, order, far, seen, places, next)
      end

    order = Enum.reverse(order)

    %{
      always: always |> Enum.reverse() |> Enum.with_index() |> Map.new(),
      behind: Map.new(order),
      pieces: pieces(order, next),
      next: next
    }
  end

  defp past([], always, order, far, seen, _places, _next), do: {always, order, far, seen}

  defp past([x | rest], always, order, far, seen, places, next) do
    case places do
      %{^x => i} ->
        past(rest, always, order, max(far, i), seen, places, next)

      _ when is_map_key(seen, x) ->
        past(rest, always, order, far, seen, places, next)

      _ ->
        order = [{x, hd(always)} | order]
        ways = Map.get(next, x, []) ++ rest
        past(ways, always, order, far, Map.put(seen, x, true), places, next)
    end
  end

  # A node with one way to it, from a node with one way on, is in the piece of that one,
  # which comes first in `order`.
  defp pieces(order, next) do
    before =
      for {from, _} <- order, tos = Map.get(next, from, []), to <- tos, reduce: %{} do
        before -> Map.update(before, to, {from, tos}, fn _ -> :several end)
      end

    for {node, _} <- order, reduce: %{} do
      pieces ->
        case before[node] do
          {from, [_]} -> Map.put(pieces, node, Map.get(pieces, from, node))
          _ -> Map.put(pieces, node, node)
        end
    end
  end

  # A shortest way to the `final` node.
  defp way([], [], _final, _next, _seen), do: nil
  defp way([], later, final, next, seen), do: way(Enum.reverse(later), [], final, next, seen)
  defp way([[final | _] = way | _], _later, final, _next, _seen), do: Enum.reverse(way)

  defp way([[x | _] = way | rest], later, final, next, seen) do
    {later, seen} =
      for y <- Map.get(next, x, []), not is_map_key(seen, y), reduce: {later, seen} do
        {later, seen} -> {[[y | way] | later], Map.put(seen, y, true)}
      end

    way(rest, later, final, next, seen)
  end

  defp next(edges) do
    edges
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {from, to} -> {from, Enum.uniq(to)} end)
  end
end
