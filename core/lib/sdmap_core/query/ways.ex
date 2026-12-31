# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCore.Query.Ways do
  @moduledoc """
  The steps of all chains of a map, forwards and backwards, as numbers in a
  few binaries. A search over much of the map (`SdmapCore.Query.Impact`)
  follows them without reading a row for each method.

  An element has its place among the sorted ids as its number. The nodes of
  `SdmapReach.Chains` that are no element have the numbers behind those.
  Each binary has the parts of the numbers one after the other, and a second
  one where each starts.
  """

  alias SdmapCore.Query.{Aspects, Index, Steps}
  alias SdmapReach.{CallTargets, Chains, Effects, Origins}
  alias SdmapSdk.Element

  @types ~w(reads writes requests publishes)
  @others for {type, {_, :out}} <- SdmapSpec.Contract.realization_links(),
              type not in @types,
              do: type
  @offer_links ~w(exposes listens handles)
  @chosen 253
  @proceed 254
  @stop 255

  @typedoc """
  A step of code: the number of its target, whether it happens,
  for a contract its `t:use/0`, else the link (or, as numbers, `:reading` if
  that is `SdmapReach.unstored?/1` and nil if not), and what the target
  goes on to where it intercepts it (`t:SdmapCore.Query.Aspects.tree/0`). It is
  `:chosen` where `SdmapCore.Query.Steps.chosen?/1` says so.
  """
  @type step ::
          {non_neg_integer(), Effects.happens(), use() | SdmapSdk.Link.t() | :reading | nil,
           [step()] | :proceed}
          | {:chosen, step()}

  @typedoc """
  How code uses a contract: the type of the link, the link (or its number, see
  `link/2`), and whether the code does not wait for it (`Steps.open?/2`).
  """
  @type use :: {String.t(), SdmapSdk.Link.t() | non_neg_integer(), boolean()}

  @typedoc "An entry by its id, whether code uses it, and the ids of the methods that receive it."
  @type trigger :: {String.t(), boolean(), [String.t()], [String.t()]}

  @doc """
  The rows of the index that hold the steps of its map. `index` has its other
  rows, and `targets` is what the calls of the map run.
  """
  @spec rows(Index.t(), [SdmapSdk.Link.t()], CallTargets.t()) :: [{term(), term()}]
  def rows(index, links, targets) do
    ids = Tuple.to_list(index.ids)
    numbers = ids |> Enum.with_index() |> Map.new()
    index = Index.brief(index)
    elements = Index.elements(index, ids)
    access = Steps.access(index)
    {steps, effects} = steps(elements, access, {numbers, index})
    others = others(links, numbers)
    count = length(ids)

    [
      {{:ways, :steps}, telling(steps, others, Index.gaps(index), count)},
      {{:ways, :heights}, heights(steps, count)},
      {{:ways, :others}, others},
      for({link, n} <- effects, do: {{:effect, n}, link})
      | backwards(elements, links, targets, {index, access, numbers})
    ]
    |> List.flatten()
  end

  # ---- Forwards ----

  defp steps(elements, access, at) do
    {parts, {links, _count}} =
      Enum.map_reduce(elements, {[], 0}, fn e, links ->
        if contract?(e),
          do: {<<>>, links},
          else:
            e
            |> access.outgoing.(nil)
            |> following()
            |> Enum.map_reduce(links, &encode(&1, &2, at))
      end)

    {packed(parts), links}
  end

  defp following(steps),
    do: Enum.reject(steps, &(is_tuple(&1) and SdmapReach.unused?(elem(&1, 0))))

  defp encode(:proceed, links, _at), do: {<<@proceed>>, links}

  defp encode({_link, steps}, links, at),
    do: Enum.map_reduce(steps, links, &step(&1, &2, at))

  defp step({link, target, possible, inner}, {links, count}, {numbers, index} = at) do
    type = if contract?(target), do: Enum.find_index(@types, &(&1 == link.type))
    open = bit(if(type, do: Steps.open?(link, index), else: SdmapReach.unstored?(link)))
    {inside, tail} = if inner == :proceed, do: {1, []}, else: {0, inner}
    nested = bit(tail != [])
    n = Map.fetch!(numbers, target.id)
    only_if = bit(Aspects.conditional?(link))

    head =
      <<0::1, bit(possible)::1, inside::1, nested::1, open::1, type || 4::3, only_if::1, n::31>>

    {own, links} =
      if type,
        do: {<<count::32>>, {[{link, count} | links], count + 1}},
        else: {[], {links, count}}

    {tail, links} = Enum.map_reduce(tail, links, &step(&1, &2, at))
    head = if Steps.chosen?(link), do: [@chosen, head], else: head
    {[head, own, tail | if(nested == 1, do: [<<@stop>>], else: [])], links}
  end

  # The steps without those to code that tells nothing: that uses no contract,
  # however far it leads, nor leads to an element with `diagnostics` (`gaps`).
  defp telling(steps, {_none, others}, gaps, count) do
    targets = for n <- 0..(count - 1)//1, do: {n, steps |> cut(n) |> decode([]) |> targets()}
    using = for {n, to} <- targets, to == nil or :binary.at(others, n) == 1, do: n

    callers =
      for({n, [_ | _] = to} <- targets, m <- to, do: {m, n})
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))

    telling = Origins.leading(using ++ for({n, _id, _parent} <- gaps, do: n), callers)
    packed(for n <- 0..(count - 1)//1, do: steps |> cut(n) |> kept(telling))
  end

  defp kept(<<>>, _telling), do: []
  defp kept(<<@proceed, rest::binary>>, telling), do: [@proceed | kept(rest, telling)]

  defp kept(data, telling) do
    {step, rest} = decoded(data)

    case plain(step) do
      {n, _happens, use, []} when not is_tuple(use) and not is_map_key(telling, n) ->
        kept(rest, telling)

      _ ->
        [binary_part(data, 0, byte_size(data) - byte_size(rest)) | kept(rest, telling)]
    end
  end

  defp plain({:chosen, step}), do: step
  defp plain(step), do: step

  defp bit(true), do: 1
  defp bit(false), do: 0

  @doc """
  What the code with a number does, in order, as `t:SdmapCore.Query.Aspects.out/0` has it,
  without steps to code that uses no contract and leads to no gap (`Index.gaps/1`).
  """
  @spec steps(Index.t(), non_neg_integer()) :: [step() | :proceed]
  def steps(index, n), do: index |> part(:steps, n) |> decode([])

  defp decode(<<>>, acc), do: Enum.reverse(acc)
  defp decode(<<@proceed, rest::binary>>, acc), do: decode(rest, [:proceed | acc])

  defp decode(data, acc) do
    {step, rest} = decoded(data)
    decode(rest, [step | acc])
  end

  defp decoded(
         <<0::1, possible::1, inside::1, nested::1, open::1, type::3, only_if::1, n::31,
           rest::binary>>
       ) do
    happens = happens(possible == 1, only_if == 1)

    {use, rest} =
      if type < 4,
        do: with(<<link::32, rest::binary>> <- rest, do: {{type(type), link, open == 1}, rest}),
        else: {if(open == 1, do: :reading), rest}

    {inner, rest} = if nested == 1, do: inner(rest, []), else: {[], rest}
    {{n, happens, use, if(inside == 1, do: :proceed, else: inner)}, rest}
  end

  defp decoded(<<@chosen, rest::binary>>) do
    {step, rest} = decoded(rest)
    {{:chosen, step}, rest}
  end

  defp happens(true, _only_if), do: :possible
  defp happens(false, true), do: :conditional
  defp happens(false, false), do: :always

  defp inner(<<@stop, rest::binary>>, acc), do: {Enum.reverse(acc), rest}

  defp inner(data, acc) do
    {step, rest} = decoded(data)
    inner(rest, [step | acc])
  end

  for {type, n} <- Enum.with_index(@types), do: defp(type(unquote(n)), do: unquote(type))

  @doc "The steps of `t:SdmapCore.Query.Aspects.tree/0` with the numbers of their targets."
  @spec numbered([Aspects.tree()], Index.t()) :: [step()]
  def numbered(steps, index) do
    for {link, target, possible, inner} <- steps do
      inner = if inner == :proceed, do: inner, else: numbered(inner, index)
      n = Index.number(index, target.id)
      happens = happens(possible, Aspects.conditional?(link))

      cond do
        contract?(target) -> {n, happens, {link.type, link, Steps.open?(link, index)}, inner}
        Steps.chosen?(link) -> {:chosen, {n, happens, link, inner}}
        true -> {n, happens, link, inner}
      end
    end
  end

  @doc "The link of a step to a contract, by its number."
  @spec link(Index.t(), non_neg_integer() | SdmapSdk.Link.t()) :: SdmapSdk.Link.t()
  def link(index, n) when is_integer(n), do: Index.effect(index, n)
  def link(_index, link), do: link

  # By the number of each code whether it uses contracts that are none of its steps,
  # such as a setting.
  defp others(links, numbers) do
    from = for l <- links, l.type in @others, into: %{}, do: {numbers[l.from], true}
    {<<>>, for(n <- 0..(map_size(numbers) - 1)//1, into: <<>>, do: <<bit(from[n] == true)>>)}
  end

  # By the number of each code that uses no contract, however far: how many
  # links it leads on, below 255, else 255 (also where it calls itself).
  defp heights(steps, count) do
    heights = Enum.reduce(0..(count - 1)//1, %{}, &height([&1], steps, &2))
    {<<>>, for(n <- 0..(count - 1)//1, into: <<>>, do: <<heights[n]>>)}
  end

  # A method is on the stack a second time (`{n, targets}`) behind its targets.
  defp height([], _steps, heights), do: heights

  defp height([{n, targets} | rest], steps, heights) do
    most = targets |> Enum.map(&Map.get(heights, &1, 255)) |> Enum.max(fn -> -1 end)
    height(rest, steps, Map.put(heights, n, min(most + 1, 255)))
  end

  defp height([n | rest], steps, heights) when is_map_key(heights, n),
    do: height(rest, steps, heights)

  defp height([n | rest], steps, heights) do
    case steps |> cut(n) |> decode([]) |> targets() do
      nil ->
        height(rest, steps, Map.put(heights, n, 255))

      targets ->
        # Until its height is known, it is none to what it leads to.
        height(targets ++ [{n, targets} | rest], steps, Map.put(heights, n, 255))
    end
  end

  # What code goes on to, or nil if it uses a contract.
  defp targets(:proceed), do: []

  defp targets(steps) do
    of = Enum.map(steps, &target/1)
    if nil in of, do: nil, else: Enum.concat(of)
  end

  defp target({:chosen, step}), do: target(step)

  defp target({n, _happens, use, inner}) when not is_tuple(use),
    do: with(of when of != nil <- targets(inner), do: [n | of])

  defp target({_n, _happens, _use, _inner}), do: nil
  defp target(:proceed), do: []

  @doc "Whether code uses no contract, however far it leads, and leads on by at most `most` links."
  @spec quiet?(Index.t(), String.t(), integer()) :: boolean()
  def quiet?(index, id, most) do
    {_none, heights} = Index.ways(index, :heights)
    height = :binary.at(heights, Index.number(index, id))
    height < 255 and height <= most
  end

  @typedoc """
  What a chain knows of code by its number: that it went through it (`:seen`),
  that it leads to a contract by way of other code (`:leads`), only by way of code
  that is `:seen` (`:past`), or to none (`:none`).
  """
  @type marks :: %{non_neg_integer() => :seen | :leads | :past | :none}

  @doc """
  Whether code leads to a contract by way of code that the chain has not `:seen`,
  and `marks` with what the search found. If it does not, neither does what it
  leads to: going through it would find nothing.
  """
  @spec leads?(Index.t(), non_neg_integer(), marks()) :: {boolean(), marks()}
  def leads?(index, n, marks) do
    if marks[n] == :leads,
      do: {true, marks},
      else: search(n, {Index.ways(index, :steps), Index.ways(index, :others)}, marks)
  end

  # Depth first. Code that leads back to code above it is only done with the
  # first of these (Tarjan's algorithm): `at` has the code found by its place in
  # this order, and `open` the code that is not done, the last one first.
  defp search(n, ways, marks) do
    {found, {marks, _at, _open}} = visit(n, ways, {Map.delete(marks, n), %{}, []})
    {found == :leads, marks}
  end

  # How far up the code leads back, and whether to code that is `:seen`
  # (`:past`) or to none; or `:leads`.
  defp visit(n, {steps, {_none, others}} = ways, {marks, at, open}) do
    place = map_size(at)
    to = if :binary.at(others, n) == 0, do: steps |> cut(n) |> decode([]) |> targets()

    case below(to, {place, :none}, ways, {marks, Map.put(at, n, place), [n | open]}) do
      {:leads, {marks, at, open}} -> {:leads, {Map.put(marks, n, :leads), at, open}}
      {{^place, mark} = found, {marks, at, open}} -> {found, done(open, n, mark, marks, at)}
      found -> found
    end
  end

  defp below(nil, _found, _ways, state), do: {:leads, state}
  defp below([], found, _ways, state), do: {found, state}

  defp below([n | rest], {low, mark} = found, ways, {marks, at, _open} = state) do
    case {marks, at} do
      {%{^n => :none}, _} -> below(rest, found, ways, state)
      {%{^n => :leads}, _} -> {:leads, state}
      {%{^n => _seen}, _} -> below(rest, {low, :past}, ways, state)
      {_, %{^n => place}} -> below(rest, {min(low, place), mark}, ways, state)
      _ -> n |> visit(ways, state) |> beside(rest, found, ways)
    end
  end

  defp beside({:leads, state}, _rest, _found, _ways), do: {:leads, state}

  defp beside({{place, mark}, state}, rest, {low, before}, ways) do
    mark = if :past in [mark, before], do: :past, else: :none
    below(rest, {min(low, place), mark}, ways, state)
  end

  defp done([n | open], n, mark, marks, at), do: {Map.put(marks, n, mark), at, open}
  defp done([m | open], n, mark, marks, at), do: done(open, n, mark, Map.put(marks, m, mark), at)

  # ---- Backwards ----

  defp backwards(elements, links, targets, {index, access, numbers}) do
    exposed = for e <- elements, n = Index.exposed(index, e.id), do: {e, n}
    ranks = Map.new(exposed, fn {e, n} -> {e.id, n} end)
    chains = Chains.new(elements, links, targets, points(links, ranks, index))
    numbers = more(chains, numbers)
    count = map_size(numbers)

    # Also those that no entry leads to: a path may start anywhere.
    callers =
      for({from, to} <- chains.steps, node <- to, do: {numbers[node], numbers[from]})
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))

    entries =
      for {node, of} <- chains.entries,
          do: {numbers[node], for({_, e} <- of, uniq: true, do: ranks[e])}

    [
      {{:ways, :callers}, listed(callers, count)},
      {{:ways, :keys}, keys(numbers)},
      {{:ways, :entries}, listed(entries, count)},
      for({e, n} <- exposed, do: {{:trigger, n}, trigger(e, index, access)}),
      for({id, nodes} <- own(chains, numbers), do: {{:nodes, id}, nodes})
    ]
  end

  # Where the entries lead into the code.
  defp points(links, ranks, index) do
    for l <- links,
        l.type in @offer_links and is_map_key(ranks, l.to),
        match?(%Element{type: "function"}, Index.element(index, l.from)),
        uniq: true,
        do: %{
          entry: l.to,
          method: l.from,
          calls: SdmapReach.named(l)
        }
  end

  # The numbers of the nodes of the chains, behind those of the elements.
  defp more(chains, numbers) do
    chains.steps
    |> Map.keys()
    |> Enum.concat(chains.steps |> Map.values() |> Enum.concat())
    |> Enum.concat(Map.keys(chains.entries))
    |> Enum.reject(&is_map_key(numbers, &1))
    |> Enum.uniq()
    |> Enum.sort_by(&{not between?(&1), &1})
    |> Enum.with_index(map_size(numbers))
    |> Enum.into(numbers)
  end

  # Whether a node only stands for what a call of a method may run, and is no
  # step of its own. These have the first numbers behind those of the elements.
  defp between?({:in, _home, node}), do: between?(node)
  defp between?({tag, _id}) when tag in [:contract, :only, :start], do: false
  defp between?(node), do: is_tuple(node)

  defp keys(numbers) do
    keys = for {node, n} <- numbers, between?(node), do: n
    {first, last} = Enum.min_max(keys, fn -> {0, -1} end)
    {<<first::32>>, <<last + 1::32>>}
  end

  # For the methods with several nodes (`SdmapReach.Chains`): the nodes of the
  # method itself, those where only code round it runs, and by contract the one
  # where the method uses it.
  defp own(chains, numbers) do
    for({node, n} <- numbers, is_tuple(node), own = place(node, n), own != nil, do: own)
    |> Enum.concat(for {method, _homes} <- chains.within, do: {method, {:node, numbers[method]}})
    |> Enum.concat(
      for {{tag, id}, _n} <- numbers, tag in [:only, :start], do: {id, {:node, numbers[id]}}
    )
    |> Enum.uniq()
    |> Enum.sort()
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {method, own} ->
      nodes = for {:node, n} <- own, do: n

      {method,
       {if(nodes == [], do: [numbers[method]], else: nodes), for({:round, n} <- own, do: n),
        for({:use, contract, n} <- own, into: %{}, do: {contract, n})}}
    end)
  end

  defp place({:use, method, contract}, n), do: {method, {:use, contract, n}}
  defp place({:in, _home, id}, n) when is_binary(id), do: {id, {:node, n}}
  defp place({:in, _home, {:outer, id, _gate}}, n), do: {id, {:round, n}}
  defp place({:in, _home, {:start, id}}, n), do: {id, {:node, n}}
  defp place({:outer, id, _gate}, n), do: {id, {:round, n}}
  defp place({tag, id}, n) when tag in [:only, :start], do: {id, {:node, n}}
  defp place(_node, _n), do: nil

  # The methods that receive an entry: those that offer it themselves (also as
  # a listener that may not receive it), and those a `matches` link joins to it.
  defp trigger(entry, index, access) do
    {sure, possible} =
      for {_link, steps} <- access.receivers.(entry),
          {link, method, possible} <- flat(steps),
          link.type != "intercepts" do
        {method.id, possible and link.attributes["heuristic"] != true}
      end
      |> Enum.split_with(&(not elem(&1, 1)))

    {entry.id, Steps.users(entry, index) != [], Enum.map(sure, &elem(&1, 0)),
     Enum.map(possible, &elem(&1, 0))}
  end

  defp flat(steps),
    do: Enum.flat_map(steps, fn {link, method, p, inner} -> [{link, method, p} | flat(inner)] end)

  @doc """
  The entries that the nodes lead back to, by their number among all entries,
  sorted, and a function that tells whether the search came to a method.
  """
  @spec entries(Index.t(), [non_neg_integer()]) ::
          {[non_neg_integer()], (String.t() -> boolean())}
  def entries(index, nodes) do
    callers = Index.ways(index, :callers)
    of = Index.ways(index, :entries)
    seen = back(nodes, callers, %{})
    found = for {n, _} <- seen, e <- numbers(of, n), into: %{}, do: {e, true}

    came? = fn id ->
      Enum.any?([id | Index.saving(index, id)], fn id ->
        {nodes, round, _uses} = nodes(index, id)
        Enum.any?(nodes ++ round, &is_map_key(seen, &1))
      end)
    end

    {found |> Map.keys() |> Enum.sort(), came?}
  end

  defp back([], _callers, seen), do: seen
  defp back([n | rest], callers, seen) when is_map_key(seen, n), do: back(rest, callers, seen)

  defp back([n | rest], callers, seen),
    do: callers |> numbers(n) |> Kernel.++(rest) |> back(callers, Map.put(seen, n, true))

  @doc """
  A function that gives how many links a method is away from the nodes, or
  nil if it does not lead to them by `most` links (nil: however many). A chain
  may need more, never fewer.
  """
  @spec distances(Index.t(), [{non_neg_integer(), non_neg_integer()}], pos_integer() | nil) ::
          (String.t() -> non_neg_integer() | nil)
  def distances(index, nodes, most) do
    {<<first::32>>, <<last::32>>} = Index.ways(index, :keys)
    at = nodes |> Enum.group_by(&elem(&1, 1), &elem(&1, 0))
    seen = levels(0, at, {Index.ways(index, :callers), first, last}, most, %{})

    fn id ->
      for(n <- at(index, id), d = seen[n], do: d) |> Enum.min(fn -> nil end)
    end
  end

  defp levels(_distance, at, _ways, _most, seen) when at == %{}, do: seen
  defp levels(distance, _at, _ways, most, seen) when distance > most, do: seen

  defp levels(distance, at, ways, most, seen) do
    {level, at} = Map.pop(at, distance, [])
    {seen, next} = level(level, distance, ways, seen, [])
    at = if next == [], do: at, else: Map.update(at, distance + 1, next, &(next ++ &1))
    levels(distance + 1, at, ways, most, seen)
  end

  defp level([], _distance, _ways, seen, next), do: {seen, next}

  defp level([n | rest], distance, ways, seen, next) when is_map_key(seen, n),
    do: level(rest, distance, ways, seen, next)

  defp level([n | rest], distance, {callers, first, last} = ways, seen, next) do
    {keys, methods} = callers |> numbers(n) |> Enum.split_with(&(&1 >= first and &1 < last))
    level(keys ++ rest, distance, ways, Map.put(seen, n, distance), methods ++ next)
  end

  @doc "The nodes where a method runs, or the one where it uses `contract`."
  @spec at(Index.t(), String.t(), String.t() | nil) :: [non_neg_integer()]
  def at(index, id, contract \\ nil) do
    for id <- [id | Index.saving(index, id)],
        {nodes, _round, uses} = nodes(index, id),
        n <- if(contract, do: [Map.get(uses, contract, hd(nodes))], else: nodes),
        do: n
  end

  defp nodes(index, id), do: Index.nodes(index, id) || {[Index.number(index, id)], [], %{}}

  # ---- The binaries ----

  defp listed(lists, count) do
    lists = Map.new(lists)

    packed(
      for n <- 0..(count - 1)//1 do
        lists |> Map.get(n, []) |> Enum.sort() |> Enum.map(&<<&1::32>>)
      end
    )
  end

  defp packed(parts) do
    parts = Enum.map(parts, &IO.iodata_to_binary/1)
    {starts, size} = Enum.map_reduce(parts, 0, &{<<&2::32>>, &2 + byte_size(&1)})
    {IO.iodata_to_binary([starts, <<size::32>>]), IO.iodata_to_binary(parts)}
  end

  defp part(index, kind, n), do: index |> Index.ways(kind) |> cut(n)

  defp cut({starts, data}, n) do
    if (n + 2) * 4 <= byte_size(starts) do
      <<from::32, to::32>> = binary_part(starts, n * 4, 8)
      binary_part(data, from, to - from)
    else
      <<>>
    end
  end

  defp numbers(lists, n), do: for(<<m::32 <- cut(lists, n)>>, do: m)

  defp contract?(element), do: SdmapSpec.Contract.concept(element.type) != nil
end
