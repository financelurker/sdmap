# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapUml.Requests do
  @moduledoc """
  Which call in a method's `control_flow` makes each of its requests and
  publications, and which code handles them, so that every diagram shows
  a call with an effect at its place and follows it to its handler.

  A `requests` or `publishes` link of a method is placed at a `call` node:

    1. **gRPC, exactly:** a call of a stub method
       (`SdmapReach.stub_address/3`) with address A makes the method's links to the gRPC operations with
       address A (several namespaces stay alternatives).
    2. **By `nodes`:** the calls that the link names make it. A call that
       does more than that stays a step of its own, and the link stands
       behind it: a call of a method of the application, and one that
       runs a function (`forEach`), also where the link names the
       function (see `SdmapReach.Order.runs/1`). The calls of the same
       outer class right before and after it on its line join it, past
       calls of the standard library for an argument.
    3. **By `lines`:** on each line of the link's `lines`, the call into a
       client library (not code of the application, no call that prepares
       a message, no plain getter or setter), the first one outside the
       standard library of the language if there is one, makes it, together with the calls of the same
       outer class right after it (a fluent chain such as
       `post().uri().body().retrieve()`), which join it. Links on the same
       line go to the same call.
    4. Without any of these, the link stays unplaced: the diagram shows it on
       the method as a whole, as before.

  What the framework sends once the method is over (`SdmapReach.Order.after_method/1`)
  is no call of the method: it stands at the `return` that it goes with, or
  behind the whole method.

  A `reads` or `writes` link of the method itself stands at the call that does it,
  as `SdmapReach.Order.uses/2` places it.

  The result depends only on the map, not on the order of its elements
  and links.
  """

  alias SdmapReach.{Order, Transaction, Words}
  alias SdmapSdk.{ControlFlow, Element, Link}

  @placed ~w(requests publishes)
  @accesses ~w(reads writes)

  @typedoc "What placing reads from the map (see `index/2`)."
  @type t :: %{
          links: %{String.t() => [Link.t()]},
          accesses: %{String.t() => [Link.t()]},
          by_id: %{String.t() => Element.t()},
          by_key: %{String.t() => Element.t()},
          builders: SdmapUml.Prepare.builders(),
          roots: MapSet.t(String.t()),
          reach: SdmapReach.access(),
          unread: boolean()
        }

  @typedoc """
  The placement of a method's links: for each `call` node (by its index
  in the control flow) the links it makes, sorted; those that stand
  behind a step that does more than that; the nodes of a fluent
  chain that join the call before them, each with that call's index; what the
  framework sends at a `return` and what it sends behind the whole method; the data
  that the method itself reads and writes, by the node that does it (`nil`: no one
  knows which); and the links that no call makes.
  """
  @type placement :: %{
          calls: %{non_neg_integer() => [Link.t()]},
          behind: %{non_neg_integer() => [Link.t()]},
          joined: %{non_neg_integer() => non_neg_integer()},
          returned: %{non_neg_integer() => [Link.t()]},
          ended: [Link.t()],
          accesses: %{(non_neg_integer() | nil) => [Link.t()]},
          unplaced: [Link.t()]
        }

  @doc "What `place/2` and `handlers/2` read from a map's elements and links."
  @spec index([Element.t()], [Link.t()]) :: t()
  def index(elements, links) do
    sorted = Enum.sort_by(elements, & &1.id)

    %{
      links: by_method(links, @placed),
      accesses: by_method(links, @accesses),
      by_id: Map.new(sorted, &{&1.id, &1}),
      by_key: for(e <- sorted, e.type in ["unit", "function"], into: %{}, do: {e.key, e}),
      builders: SdmapUml.Prepare.builders(elements),
      roots: for(%{type: "namespace", key: k} <- sorted, into: MapSet.new(), do: root(k)),
      reach: SdmapReach.access(elements, links),
      unread: Words.unread?(elements)
    }
  end

  defp by_method(links, types) do
    links
    |> Enum.filter(&(&1.type in types))
    |> Enum.group_by(& &1.from)
    |> Map.new(fn {id, ls} -> {id, in_order(ls)} end)
  end

  defp in_order(links), do: Enum.sort_by(links, &{&1.type, &1.to})

  @doc "Where no link of a method is placed."
  @spec nothing() :: placement()
  def nothing do
    %{
      calls: %{},
      behind: %{},
      joined: %{},
      returned: %{},
      ended: [],
      accesses: %{},
      unplaced: []
    }
  end

  @doc "Places the links of `method` to contracts and data at its calls."
  @spec place(Element.t(), t()) :: placement()
  def place(%Element{} = method, index) do
    links = Map.get(index.links, method.id, [])
    accesses = Map.get(index.accesses, method.id, [])
    nodes = get_in(method.attributes, ["control_flow", "nodes"])

    if (links == [] and accesses == []) or not is_list(nodes) do
      %{nothing() | unplaced: links, accesses: at_uses(accesses, Order.lines(nil))}
    else
      {after_method, links} = Enum.split_with(links, &Order.after_method/1)
      lines = Order.lines(method.attributes["control_flow"])
      {ended, returned} = after_method |> at_uses(lines) |> Map.pop(nil, [])

      calls =
        for {%{"kind" => "call", "method" => key} = n, i} <- Enum.with_index(nodes),
            is_binary(key) and n["lambda"] != true,
            do: {i, key, n["line"], n["standard_library"] == true}

      stubs = exact(calls, links, method, index)
      placed = stubs |> Map.values() |> List.flatten() |> MapSet.new()
      rest = Enum.reject(links, &MapSet.member?(placed, &1))
      {named, rest} = Enum.split_with(rest, &is_map_key(&1.attributes, "nodes"))
      {behind, named} = by_nodes(calls, named, method, index)
      exact = Map.merge(stubs, named, fn _i, a, b -> a ++ b end)
      taken = MapSet.new(Map.keys(exact))
      {by_line, joined} = by_lines(calls, rest, taken, index)
      joined = Map.merge(joined, around(calls, named, index))

      result = Map.merge(exact, by_line, fn _i, a, b -> a ++ b end)
      done = for {_i, ls} <- Enum.concat(result, behind), l <- ls, into: MapSet.new(), do: l

      %{
        calls:
          Map.new(result, fn {i, ls} ->
            {i, ls |> Enum.uniq() |> in_order()}
          end),
        behind: behind,
        joined: joined,
        returned: returned,
        ended: ended,
        accesses: accesses |> at_uses(lines) |> reached(method.attributes["control_flow"]),
        unplaced: Enum.reject(links, &MapSet.member?(done, &1))
      }
    end
  end

  # At which node each link is: the last call of a line, `nil` without any.
  defp at_uses(links, lines) do
    for l <- links,
        node <- with([] <- Order.uses(lines, l), do: [[nil]]) |> Enum.map(&List.last/1),
        uniq: true do
      {node, l}
    end
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  # A copy of a step where the code never gets to (such as a `finally` behind a call that
  # always throws) says nothing beside the others.
  defp reached(accesses, _flow) when accesses == %{}, do: %{}

  defp reached(accesses, flow) do
    {dead, live} = Map.split(accesses, MapSet.to_list(ControlFlow.unreached(flow)))
    there = for {_node, links} <- live, l <- links, into: MapSet.new(), do: l

    for {node, links} <- dead,
        [_ | _] = links <- [Enum.reject(links, &(&1 in there))],
        into: live do
      {node, links}
    end
  end

  @doc """
  The code that handles what `links` lead to (see `SdmapReach.offerers/2`),
  each once, with whether it is only possible and when it gets that
  (`SdmapReach.Words.received/1`), those of one contract in the order in which they run, else
  sorted by whether it is only possible, then key and id.
  """
  @spec handlers([Link.t()], t()) :: [{Element.t(), boolean(), [String.t()]}]
  def handlers(links, index) do
    handlers =
      for offers <- offers(links, index), {offer, code, possible} <- offers do
        {code, possible, Words.received(offer)}
      end

    handlers =
      if match?([_], Enum.uniq_by(links, & &1.to)),
        do: handlers,
        else: Enum.sort_by(handlers, fn {code, possible, _} -> {possible, code.key, code.id} end)

    Enum.uniq_by(handlers, fn {code, _, _} -> code.id end)
  end

  @doc "What an output says where nothing handles what `links` lead to (`handlers/2`)."
  @spec unserved([Link.t()], t()) :: String.t()
  def unserved(links, index) do
    type = if Enum.all?(links, &(&1.type == "publishes")), do: "publishes", else: "requests"
    Words.unserved(type, index.unread)
  end

  @doc """
  In which order the listeners of what `links` send run (`SdmapReach.Transaction.order/1`):
  in `:any` if that is so for one of several contracts, else beside each other.
  """
  @spec order([Link.t()], t()) :: :any | :fixed | nil
  def order(links, index) do
    orders =
      for offers <- offers(links, index),
          do: Transaction.order(for {offer, _code, _possible} <- offers, do: offer)

    case orders do
      [order] -> order
      orders -> if :any in orders, do: :any
    end
  end

  @doc """
  The handlers (`handlers/2`) of the one event that `links` send by when they run
  (`SdmapReach.Transaction.groups/1`), all of which get it; `nil` if only one of several may.
  """
  @spec groups([Link.t()], t()) ::
          [{:now | String.t() | :beside, :fixed | :any, [{Element.t(), boolean(), [String.t()]}]}]
          | nil
  def groups(links, index) do
    with [offers] <- offers(links, index),
         [_ | _] = groups <- Transaction.groups(for {offer, _, _} <- offers, do: offer) do
      by_id = Map.new(handlers(links, index), fn {code, _, _} = handler -> {code.id, handler} end)

      for {moment, order, listens} <- groups,
          do: {moment, order, listens |> Enum.map(&by_id[&1.from]) |> Enum.uniq()}
    else
      _ -> nil
    end
  end

  @doc """
  The listeners of what `links` send, each with its link (`SdmapReach.Transaction.heard/2`),
  in the order in which they run.
  """
  @spec listens([Link.t()], t()) :: [{Link.t(), Element.t()}]
  def listens(links, index) do
    listens =
      for to <- links |> Enum.map(& &1.to) |> Enum.uniq(),
          {%{type: "listens"} = offer, code, _possible} <- offers(to, index),
          do: {Transaction.heard(offer, to), code}

    Enum.uniq_by(listens, fn {_link, code} -> code.id end)
  end

  defp offers(links, index) when is_list(links) do
    for to <- links |> Enum.map(& &1.to) |> Enum.uniq(),
        is_map_key(index.by_id, to),
        do: offers(to, index)
  end

  defp offers(id, index) do
    contract = index.by_id[id]
    if contract, do: SdmapReach.offerers(contract, index.reach), else: []
  end

  @doc """
  How diagrams name a contract: its `short_name`, such as a gRPC method
  without the package of its service (`Pricing/GetQuote`), else its name as
  `SdmapSpec.Contract.shown_name/1` gives it.
  """
  @spec contract_name(Element.t()) :: String.t()
  def contract_name(%Element{attributes: %{"short_name" => short}}) when is_binary(short),
    do: short

  def contract_name(element), do: SdmapSpec.Contract.shown_name(element)

  # Rule 1: calls of stub methods.
  defp exact(calls, links, method, index) do
    for {i, key, _line, _standard} <- calls,
        address = SdmapReach.stub_address(method, key, index.by_key[key]),
        address != nil,
        ls = Enum.filter(links, &(target(&1, index) == address)),
        ls != [],
        into: %{},
        do: {i, ls}
  end

  defp target(link, index) do
    case index.by_id[link.to] do
      %Element{attributes: %{"contract" => %{"technology" => t, "address" => a}}} -> {t, a}
      _ -> nil
    end
  end

  # Rule 2: the calls that a link names, first those that do more.
  defp by_nodes(_calls, [], _method, _index), do: {%{}, %{}}

  defp by_nodes(calls, links, method, index) do
    runs = Order.runs(method.attributes["control_flow"])
    running = MapSet.new(Map.values(runs))
    keys = Map.new(calls, fn {i, key, _line, _standard} -> {i, key} end)

    for(l <- links, i <- l.attributes["nodes"], do: {Map.get(runs, i, i), l})
    |> Enum.uniq()
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.split_with(fn {i, _links} ->
      i in running or not is_map_key(keys, i) or code?(keys[i], index)
    end)
  end

  # The calls of the fluent chain of each call that a link names, each with
  # that call: another use of the same method starts a chain of its own.
  defp around(_calls, named, _index) when named == %{}, do: %{}

  defp around(calls, named, index) do
    clients =
      for {i, key, _, _} <- calls, is_map_key(named, i), into: MapSet.new(), do: outer(key)

    calls
    |> Enum.reject(fn {_i, key, _line, standard} ->
      application?(key, index) or (standard and not MapSet.member?(clients, outer(key)))
    end)
    |> Enum.chunk_by(fn {_i, key, line, _standard} -> {line, outer(key)} end)
    |> Enum.flat_map(&(chained(&1, named) ++ chained(Enum.reverse(&1), named)))
    |> Map.new()
  end

  # The calls of a chain that follow one that `named` has, up to the next.
  defp chained(calls, named) do
    calls
    |> Enum.flat_map_reduce(nil, fn
      {i, key, _line, _standard}, _last when is_map_key(named, i) -> {[], {i, key}}
      {_i, key, _line, _standard}, {_named, key} -> {[], nil}
      _call, nil -> {[], nil}
      {i, _key, _line, _standard}, {named, _} = last -> {[{i, named}], last}
    end)
    |> elem(0)
  end

  # Rule 3: the call into a client library on each line of `lines`.
  defp by_lines(calls, links, taken, index) do
    on_line = Enum.group_by(calls, &elem(&1, 2))

    anchors =
      for l <- links,
          line <- Map.get(l.attributes, "lines", []),
          chain = chain(Map.get(on_line, line, []), taken, index),
          chain != [],
          do: {chain, l}

    calls =
      for {[i | _], l} <- anchors, reduce: %{}, do: (acc -> Map.update(acc, i, [l], &[l | &1]))

    joined =
      for {[i | rest], _} <- anchors, j <- rest, into: %{}, do: {j, i}

    {calls, joined}
  end

  # The indexes of the anchor call on a line and of the calls of its
  # fluent chain, or `[]`.
  defp chain(calls, taken, index) do
    library =
      Enum.reject(calls, fn {i, key, _, _} ->
        MapSet.member?(taken, i) or application?(key, index)
      end)

    anchor =
      Enum.find(library, fn {_, _, _, standard} -> not standard end) ||
        List.first(library)

    case anchor do
      nil ->
        []

      {i, key, _, _} ->
        outer = outer(key)

        following =
          library
          |> Enum.drop_while(fn {j, _, _, _} -> j != i end)
          |> tl()
          |> Enum.take_while(fn {_, k, _, _} -> outer(k) == outer end)

        [i | Enum.map(following, &elem(&1, 0))]
    end
  end

  # Code of the application, a call that prepares a message, or a plain
  # getter or setter: no call into a client library.
  defp application?(key, index) do
    code?(key, index) or
      SdmapUml.Prepare.step(key, index.builders) != nil or
      match?(%Element{attributes: %{"property" => _}}, index.by_key[key])
  end

  # A method in a package of the application.
  defp code?(key, index) do
    {class, _name} = split(key)
    package = class |> String.split(".") |> Enum.drop(-1) |> Enum.join(".")
    package != "" and MapSet.member?(index.roots, root(package))
  end

  defp split(key) do
    case String.split(key, "#", parts: 2) do
      [class, rest] -> {class, rest |> String.split("(", parts: 2) |> hd()}
      [class] -> {class, ""}
    end
  end

  defp outer(key), do: key |> split() |> elem(0) |> String.split("$") |> hd()

  defp root(key), do: key |> String.split(".") |> Enum.take(2) |> Enum.join(".")
end
