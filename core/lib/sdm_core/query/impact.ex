# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmCore.Query.Impact do
  @moduledoc """
  What an element sets off and what sets it off, with the decisions on the
  way: the trees behind `SdmCore.Query.impact/4` and `SdmCore.Query.path/5`.

  **Downstream**, from a method, the tree holds its **effects** (`reads`,
  `writes`, `requests` and `publishes` links to contracts) and those of
  the code it calls, directly or by dispatch, and the **decisions** of the
  methods' `control_flow` that the effects depend on, each with its
  branches; a loop holds the effects that repeat. The methods in between
  are kept in the tree as calls, but they are no steps for a reader. From
  a request, a message or written data that the map's code receives, the
  tree goes on to the methods that receive it (`receivers`), as a chain
  does (`SdmCore.Query.Reach`). Stored data that no trigger watches and
  configuration end it.

  **Upstream**, the entries of the map (as `SdmCore.Query.entries/5`
  chooses them) from which the element can be reached, each with the path
  from the entry to the element.

  A **path** keeps of a tree what lies on the way to the target: the
  effects before it, the decisions it depends on with the branch it needs
  (`must`) and the branches that leave (`exits`), and the target itself.

  `depth` counts the links followed, calls included. Everything is sorted
  by the order of the code, then by link type, key and id, so the result
  does not depend on the order of the map. The work is bounded: at most
  #{100_000} methods expanded and #{5_000} items in a tree; where a bound
  or the depth cuts the tree, it holds an item of kind `:cut`.
  """

  alias SdmCore.Query.Flow
  alias SdmSdk.{Element, Link}

  @max_expansions 100_000
  @max_size 5_000
  @max_visits 100_000
  @receiving ["requests", "publishes", "writes"]

  @typedoc "What the trees need of the map."
  @type access :: %{
          element: (String.t() -> Element.t() | nil),
          outgoing: (Element.t() -> [{Link.t(), Element.t(), boolean()}]),
          receivers: (Element.t() -> [{Link.t(), Element.t(), boolean()}]),
          ends?: (Element.t() -> boolean()),
          callers: (Element.t() -> [Element.t()]),
          users: (Element.t() -> [Element.t()]),
          offered: (Element.t() -> [Element.t()]),
          entry?: (Element.t() -> boolean())
        }

  @typedoc """
  An item of a tree. Every item has `kind` and `hit` (whether the target
  of a path is in it). By kind:

    * `:effect`: `link`, `via` (the method), `element` (the contract),
      `receivers` (items of kind `:handler`), `unknown` (`true` if the map
      cannot tell when it happens);
    * `:call`: `link`, `element` (the called method), `possible` (reached
      by dispatch), `items`, `unknown`;
    * `:handler`: `link` (the realization link of the method that
      receives), `element` (the method), `possible` (reached through a
      `matches` link), `items`;
    * `:decision`: `method`, `node`, `condition`, `computed`, `line`,
      `branches` (each `guard`, `items`, `ends`);
    * `:loop`: as a decision, with `body` (the items that repeat) and
      `stay` (the guards that stay in the loop) instead of branches;
    * `:catch`: `exception`, `items`;
    * `:cut`: `reason` (`:depth`, `:size` or `:expansions`);
    * `:start`: `element`, `items`: the tree of one of several starts
      (`downstream_all/3`).
  """
  @type item :: map()

  @doc """
  The downstream tree from `start`, a method or a contract, at most
  `depth` links deep. A contract gives its receivers (items of kind
  `:handler`).
  """
  @spec downstream(Element.t(), access(), pos_integer()) :: [item()]
  def downstream(%Element{} = start, access, depth) do
    start |> roots(access, depth, ctx([])) |> elem(0)
  end

  @doc """
  The downstream trees of several starts, as items of kind `:start`
  (`element`, `items`), one for each start that sets something off, in
  their order. They share the bounds of one tree.
  """
  @spec downstream_all([Element.t()], access(), pos_integer()) :: [item()]
  def downstream_all(starts, access, depth) do
    starts
    |> Enum.reduce({[], ctx([])}, fn start, {acc, ctx} ->
      case roots(start, access, depth, ctx) do
        {[], ctx} -> {acc, ctx}
        {items, ctx} -> {[%{kind: :start, element: start, items: items, hit: false} | acc], ctx}
      end
    end)
    |> elem(0)
    |> Enum.reverse()
  end

  @doc """
  The entries from which `target` (a method or a contract, or a list of
  them) can be reached, at most `depth` links away, each with its paths to
  it: `%{entry: contract, paths: [%{handler: item, items: path}]}`. An
  entry that is a target itself comes first, with `self: true` and
  `called`: whether code of the map requests, sends or writes to it.
  """
  @spec upstream(Element.t() | [Element.t()], access(), pos_integer()) :: [map()]
  def upstream(%Element{} = target, access, depth), do: upstream([target], access, depth)

  def upstream(starts, access, depth) do
    candidates = backward(starts, access, depth)
    targets = MapSet.new(starts, & &1.id)

    {found, _ctx} =
      candidates
      |> Enum.reject(&MapSet.member?(targets, &1.id))
      |> Enum.reduce({[], ctx(Enum.map(starts, & &1.id))}, fn entry, {acc, ctx} ->
        case paths(entry, access, depth, ctx) do
          {[], ctx} -> {acc, ctx}
          {paths, ctx} -> {[%{entry: entry, paths: paths, self: false} | acc], ctx}
        end
      end)

    self =
      for t <- Enum.sort_by(starts, &{&1.type, &1.key, &1.id}),
          contract?(t) and access.entry?.(t),
          do: %{entry: t, paths: [], self: true, called: access.users.(t) != []}

    self ++ Enum.reverse(found)
  end

  @doc """
  The paths from `from` (a method or a contract) to `to` (a method or a
  contract), at most `depth` links long: `[%{handler: item | nil, items:
  path}]`, one for each receiver of a contract `from`, one for a method.
  A path from an element to itself is just its target.
  """
  @spec path(Element.t(), Element.t() | [Element.t()], access(), pos_integer()) :: [map()]
  def path(from, %Element{} = to, access, depth), do: path(from, [to], access, depth)

  def path(from, tos, access, depth) do
    if Enum.any?(tos, &(&1.id == from.id)),
      do: [%{handler: nil, items: [%{kind: :target, element: from, item: nil}]}],
      else: from |> paths(access, depth, ctx(Enum.map(tos, & &1.id))) |> elem(0)
  end

  ## Building the tree

  defp ctx(targets),
    do: %{targets: MapSet.new(targets), memo: %{}, analyses: %{}, expansions: 0, size: 0}

  defp roots(start, access, depth, ctx) do
    if contract?(start),
      do: handlers(start, access, depth, [start.id], ctx),
      else: method_items(start, access, depth, [start.id], ctx)
  end

  defp paths(start, access, depth, ctx) do
    {items, ctx} = roots(start, access, depth, ctx)

    paths =
      if contract?(start) do
        for %{hit: true} = h <- items do
          %{handler: strip(h), items: through_handler(h, %{own: true, loop: false}, ctx)}
        end
      else
        case prune(items, %{own: true, loop: false}, ctx) do
          nil -> []
          path -> [%{handler: nil, items: path}]
        end
      end

    {paths, ctx}
  end

  defp through_handler(h, opts, ctx) do
    if target?(h.element, ctx),
      do: [%{kind: :target, element: h.element, item: nil}],
      else: prune(h.items, opts, ctx) || []
  end

  # The receivers of a contract, each with its tree.
  defp handlers(contract, access, left, stack, ctx) do
    if access.ends?.(contract) do
      {[], ctx}
    else
      contract
      |> access.receivers.()
      |> Enum.reduce({[], ctx}, fn receiver, {acc, ctx} ->
        {item, ctx} = handler(receiver, access, left, stack, ctx)
        {[item | acc], ctx}
      end)
      |> then(fn {acc, ctx} -> {Enum.reverse(acc), ctx} end)
    end
  end

  defp handler({link, method, possible}, access, left, stack, ctx) do
    {items, ctx} =
      if method.id in stack,
        do: {[], ctx},
        else: method_items(method, access, left - 1, [method.id | stack], ctx)

    item = %{
      kind: :handler,
      link: link,
      element: method,
      possible: possible,
      items: items,
      hit: target?(method, ctx) or Enum.any?(items, & &1.hit)
    }

    {item, grow(ctx, 1)}
  end

  defp method_items(method, access, left, stack, ctx) do
    key = {method.id, left}

    cond do
      left <= 0 ->
        if access.outgoing.(method) == [],
          do: {[], ctx},
          else: {[cut(:depth)], grow(ctx, 1)}

      Map.has_key?(ctx.memo, key) ->
        {items, size} = ctx.memo[key]

        if ctx.size + size > @max_size,
          do: {[cut(:size)], grow(ctx, 1)},
          else: {items, grow(ctx, size)}

      ctx.size > @max_size ->
        {[cut(:size)], ctx}

      ctx.expansions >= @max_expansions ->
        {[cut(:expansions)], ctx}

      true ->
        before = ctx.size
        ctx = %{ctx | expansions: ctx.expansions + 1}
        {items, ctx} = build(method, access, left, stack, ctx)
        {items, %{ctx | memo: Map.put(ctx.memo, key, {items, ctx.size - before})}}
    end
  end

  defp cut(reason), do: %{kind: :cut, reason: reason, hit: false}

  defp grow(ctx, n), do: %{ctx | size: ctx.size + n}

  # The items of one method: its effects and calls, placed under the
  # decisions they depend on.
  defp build(method, access, left, stack, ctx) do
    flow = method.attributes["control_flow"]
    {analysis, ctx} = analysis(method, flow, ctx)

    here = %{
      method: method,
      flow: flow,
      analysis: analysis,
      access: access,
      left: left,
      stack: stack
    }

    {events, ctx} =
      method
      |> access.outgoing.()
      |> Enum.with_index()
      |> Enum.reduce({[], ctx}, fn {step, rank}, {acc, ctx} ->
        case event(here, step, rank, ctx) do
          {nil, ctx} -> {acc, ctx}
          {event, ctx} -> {[event | acc], ctx}
        end
      end)

    events = Enum.reverse(events)
    {known, unknown} = Enum.split_with(events, &(&1.dependence != nil))

    unknown_items =
      unknown |> Enum.sort_by(& &1.rank) |> Enum.map(&Map.put(&1.item, :unknown, true))

    {arrange(known, method, analysis) ++ unknown_items, ctx}
  end

  defp analysis(method, flow, ctx) do
    case Map.fetch(ctx.analyses, method.id) do
      {:ok, a} ->
        {a, ctx}

      :error ->
        a = Flow.analyze(flow)
        {a, %{ctx | analyses: Map.put(ctx.analyses, method.id, a)}}
    end
  end

  # One step out of a method, with where it happens in the method
  # (`dependence`, `pos`) and its order among the steps (`rank`).
  defp event(here, {link, target, dispatch}, rank, ctx) do
    if contract?(target) do
      {nodes, whole?} = use_nodes(link, here.flow)
      dependence = if whole?, do: [], else: Flow.dependence(here.analysis, nodes)
      {item, ctx} = effect(link, here, target, ctx)

      {%{
         dependence: dependence,
         pos: if(whole?, do: -1, else: first(nodes)),
         rank: rank,
         item: item
       }, ctx}
    else
      call(here, link, target, dispatch, rank, ctx)
    end
  end

  defp call(here, link, target, dispatch, rank, ctx) do
    declared = if link.to == target.id, do: target, else: here.access.element.(link.to) || target
    nodes = Flow.calls_to(here.flow, declared.key)
    hit_self = target?(target, ctx)

    {items, ctx} =
      if target.id in here.stack,
        do: {[], ctx},
        else: method_items(target, here.access, here.left - 1, [target.id | here.stack], ctx)

    if items == [] and not hit_self do
      {nil, ctx}
    else
      item = %{
        kind: :call,
        link: link,
        element: target,
        possible: dispatch,
        items: items,
        unknown: false,
        hit: hit_self or Enum.any?(items, & &1.hit)
      }

      {%{
         dependence: Flow.dependence(here.analysis, nodes),
         pos: first(nodes),
         rank: rank,
         item: item
       }, grow(ctx, 1)}
    end
  end

  defp effect(link, here, contract, ctx) do
    {receivers, ctx} =
      if link.type in @receiving and here.left > 1 and contract.id not in here.stack,
        do: handlers(contract, here.access, here.left - 1, [contract.id | here.stack], ctx),
        else: {[], ctx}

    item = %{
      kind: :effect,
      link: link,
      via: here.method,
      element: contract,
      receivers: receivers,
      unknown: false,
      hit: target?(contract, ctx) or Enum.any?(receivers, & &1.hit)
    }

    {item, grow(ctx, 1)}
  end

  # The nodes of a use: its calls by line. Reading or writing without
  # lines belongs to the method as a whole (a repository method and its
  # table), so it happens when the method runs.
  defp use_nodes(link, flow) do
    nodes =
      case link.attributes["lines"] do
        lines when is_list(lines) ->
          lines |> Enum.flat_map(&Flow.calls_at(flow, &1)) |> Enum.sort()

        _ ->
          []
      end

    {nodes, nodes == [] and link.type in ["reads", "writes"]}
  end

  defp first([]), do: nil
  defp first([n | _]), do: n

  ## Arranging events under decisions

  defp pos(nil), do: 1_000_000
  defp pos(n), do: n

  defp tail(events), do: Enum.map(events, &%{&1 | dependence: tl(&1.dependence)})

  # Decision entries are resolved here, since the events of one decision
  # come in groups by guard.
  defp resolve_entries(entries, events, method, analysis) do
    Enum.flat_map(entries, fn
      {key, {:decision, d, _, _}} -> [{key, decision_items(d, events, method, analysis)}]
      other -> [other]
    end)
  end

  defp decision_items(d, events, method, analysis) do
    info = Flow.decision(analysis, d)
    mine = Enum.filter(events, &match?([{^d, _} | _], &1.dependence))

    branches =
      for guard <- info.guards do
        items =
          mine
          |> Enum.filter(&match?([{_, ^guard} | _], &1.dependence))
          |> tail()
          |> arrange(method, analysis)

        %{guard: guard, items: items, ends: info.ends[guard]}
      end

    fields = %{
      method: method,
      node: d,
      condition: info.condition,
      computed: info.computed,
      line: info.line
    }

    cond do
      Enum.all?(branches, &(&1.items == [])) ->
        []

      info.loop != nil ->
        body = for b <- branches, b.guard in info.loop, item <- b.items, do: item
        exits = for b <- branches, b.guard not in info.loop, item <- b.items, do: item
        loop = Map.merge(fields, %{kind: :loop, stay: info.loop, body: body, hit: any_hit?(body)})
        if body == [], do: exits, else: [loop | exits]

      true ->
        [
          Map.merge(fields, %{
            kind: :decision,
            branches: branches,
            hit: Enum.any?(branches, &any_hit?(&1.items))
          })
        ]
    end
  end

  defp arrange(events, method, analysis) do
    {plain, nested} = Enum.split_with(events, &(&1.dependence == []))

    heads =
      nested
      |> Enum.map(&hd(&1.dependence))
      |> Enum.uniq_by(fn
        {:catch, e} -> {:catch, e}
        {d, _} -> d
      end)

    entries =
      Enum.map(plain, &{{pos(&1.pos), 0, &1.rank}, &1.item}) ++
        Enum.map(heads, fn
          {:catch, exception} ->
            items =
              nested
              |> Enum.filter(&match?([{:catch, ^exception} | _], &1.dependence))
              |> tail()
              |> arrange(method, analysis)

            {{2_000_000, 0, exception},
             %{kind: :catch, exception: exception, items: items, hit: any_hit?(items)}}

          {d, _} ->
            {{d, 1, 0}, {:decision, d, method, analysis}}
        end)

    entries
    |> resolve_entries(nested, method, analysis)
    |> Enum.sort_by(&elem(&1, 0))
    |> Enum.flat_map(&List.wrap(elem(&1, 1)))
  end

  defp any_hit?(items), do: Enum.any?(items, & &1.hit)

  ## Paths

  # The path through `items` to the first item that holds the target, or
  # nil. `own`: the items are of the method the path goes on in, so an
  # early return blocks it; `loop`: inside a loop.
  defp prune(items, opts, ctx) do
    case Enum.split_while(items, &(not &1.hit)) do
      {_, []} -> nil
      {before, [hit | _]} -> way(before, opts) ++ through(hit, opts, ctx)
    end
  end

  # Items on the way: effects and calls as they are (without what they
  # set off elsewhere), decisions with a branch that leaves the way as
  # `must`.
  defp way(items, opts) do
    Enum.flat_map(items, fn
      %{kind: :effect} = e ->
        [strip(e)]

      %{kind: :call} = c ->
        way(c.items, %{opts | own: false})

      %{kind: :decision} = d ->
        blocking =
          for b <- d.branches,
              b.ends == :throw or (b.ends == :return and opts.own),
              do: b

        open = d.branches -- blocking

        if blocking != [] and open != [] do
          [
            must(d, Enum.map(open, & &1.guard), blocking, [], opts)
            | way(Enum.flat_map(open, & &1.items), opts)
          ]
        else
          [Map.put(d, :optional, true)]
        end

      %{kind: :loop} = l ->
        [%{l | body: way(l.body, %{opts | loop: true})}]

      %{kind: :catch} = c ->
        [%{c | items: way(c.items, opts)}]

      other ->
        [other]
    end)
  end

  defp through(%{kind: kind} = item, opts, ctx) when kind in [:effect, :call] do
    cond do
      target?(item.element, ctx) ->
        [%{kind: :target, element: item.element, item: strip(item)}]

      kind == :call ->
        prune(item.items, %{opts | own: true}, ctx) || []

      true ->
        paths =
          for %{hit: true} = h <- item.receivers,
              do: %{handler: strip(h), items: through_handler(h, %{opts | own: true}, ctx)}

        [%{kind: :crossing, effect: strip(item), paths: paths}]
    end
  end

  defp through(%{kind: :decision} = d, opts, ctx) do
    {hits, exits} = Enum.split_with(d.branches, &any_hit?(&1.items))
    paths = for b <- hits, do: %{guard: b.guard, items: prune(b.items, opts, ctx) || []}
    [must(d, Enum.map(hits, & &1.guard), exits, paths, opts)]
  end

  defp through(%{kind: :loop} = l, opts, ctx),
    do: [Map.merge(l, %{body: prune(l.body, %{opts | loop: true}, ctx) || [], inside: true})]

  defp through(%{kind: :catch} = c, opts, ctx),
    do: [%{c | items: prune(c.items, opts, ctx) || []}]

  defp must(d, guards, exits, paths, opts) do
    d
    |> Map.drop([:branches])
    |> Map.merge(%{kind: :must, guards: guards, exits: exits, paths: paths, every: opts.loop})
  end

  defp strip(%{kind: :effect} = e), do: %{e | receivers: []}
  defp strip(%{kind: kind} = c) when kind in [:call, :handler], do: %{c | items: []}

  ## Upstream

  # The entries from which the target may be reached: a search backwards
  # over calls (also by dispatch), the contracts the methods offer and
  # the code that uses those, at most `depth` links.
  defp backward(starts, access, depth) do
    found = walk_back(starts, depth, access, MapSet.new(starts, & &1.id), starts, 0)

    found
    |> Enum.filter(&(contract?(&1) and access.entry?.(&1)))
    |> Enum.uniq_by(& &1.id)
    |> Enum.sort_by(&{&1.type, &1.key, &1.id})
  end

  defp walk_back([], _left, _access, _seen, acc, _visits), do: acc
  defp walk_back(_frontier, left, _access, _seen, acc, _visits) when left < 0, do: acc
  defp walk_back(_frontier, _left, _access, _seen, acc, visits) when visits > @max_visits, do: acc

  defp walk_back(frontier, left, access, seen, acc, visits) do
    next =
      frontier
      |> Enum.flat_map(fn x ->
        if contract?(x), do: access.users.(x), else: access.callers.(x) ++ access.offered.(x)
      end)
      |> Enum.uniq_by(& &1.id)
      |> Enum.sort_by(&{&1.key, &1.id})
      |> Enum.reject(&MapSet.member?(seen, &1.id))

    seen = Enum.into(Enum.map(next, & &1.id), seen)
    walk_back(next, left - 1, access, seen, acc ++ next, visits + length(next))
  end

  defp target?(%Element{id: id}, ctx), do: MapSet.member?(ctx.targets, id)

  defp contract?(element), do: SdmSpec.Contract.concept(element.type) != nil
end
