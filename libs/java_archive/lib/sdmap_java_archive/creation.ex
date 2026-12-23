# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.Creation do
  @moduledoc """
  Where a method creates an object, step by step: a builder (`builder()`,
  then a setter per attribute, then `build()`), setters on a new object,
  a constructor that stores its arguments (a record), or a copy
  (`toBuilder()`, a `with` method that changes one attribute). A routine
  that sets attributes of an object it is given is one step. Each such
  part of a method's control flow is a step `creation` of the attribute
  `steps` of the specification, whose `parts` say which attribute gets
  which value.

  The block rests only on the data flow of the control flow (`on` and
  `from` of its calls and creations, see the specification): a call
  belongs to an object if it is made on it or on what a fluent setter of
  it returned; a value belongs to an attribute only if the data flow
  proves that it goes into that attribute's setter.

  A block takes in only what serves the creation alone:

    * the calls that start, set and build the object;
    * the calls that compute a constructor's arguments, right after it;
    * a call whose result only goes into steps of the block: inside the
      step it feeds, or before the steps if it feeds several;
    * the calls a condition right before a step tests, if the condition
      only chooses that step's value (a ternary: `paid ? "…" : "…"`);
    * a condition whose branches only hold steps and their calls;
    * a loop over elements that only adds one element to an attribute
      each time: its body holds only that, the calls that compute the
      element and conditions that skip it.

  Anything else between two steps (an effect, another object, a loop)
  splits the creation into blocks before and after it. A block has at
  least two steps, or one step and the call that builds the object.

  Everything is a pure function of the control flow and the roles of the
  methods it calls (see `SdmapJavaArchive.Creation.Roles`).
  """

  @typedoc """
  What a node does to an object:

    * `{:set, attribute}`: a setter, of the object it is called on;
    * `{:add, attribute}`: adds one element to the attribute;
    * `{:with, attribute}`: a copy of the object it is called on, with
      the attribute changed;
    * `{:fields, attributes}`: a creation whose constructor stores each
      argument in the attribute at its position;
    * `{:part, slot, attributes, adds?}`: a call of a routine that sets
      these attributes of the object it is given as argument `slot`, or
      only adds elements to them;
    * `:build`: the call that builds the object;
    * `nil`: none of these.
  """
  @type role ::
          {:set | :add | :with, String.t()}
          | {:fields, [String.t()]}
          | {:part, non_neg_integer(), [String.t()], boolean()}
          | :build
          | nil

  @max_depth 64

  @doc """
  The steps `creation` of a control flow, of layer `layer`, sorted by
  their nodes; no two share a node. `role` gives the role of a node (see
  `t:role/0`); `steps` are those of the control flow that are known (see
  `SdmapJavaArchive.Steps`), whose nodes may lie in a creation without
  belonging to it.
  """
  @spec of(map(), [map()], String.t(), (map() -> role())) :: [map()]
  def of(%{"nodes" => nodes, "edges" => edges}, steps, layer, role) do
    roles = nodes |> Enum.with_index() |> Map.new(fn {n, i} -> {i, role.(n)} end)

    if Enum.any?(roles, fn {_, role} -> step?(role) end),
      do:
        nodes
        |> blocks(edges, roles, skip(nodes, steps))
        |> Enum.flat_map(&step(&1, layer, steps, List.to_tuple(nodes))),
      else: []
  end

  # What only walks elements or is mechanics, and reads of fields, whose
  # values the data flow has.
  defp skip(nodes, steps) do
    reads = for {%{"kind" => "read"}, i} <- Enum.with_index(nodes), do: i
    MapSet.new(reads ++ Enum.flat_map(steps, & &1["nodes"]))
  end

  # A block as a step of the specification. A known step that is not
  # wholly in it, such as the loop whose body it stands in, keeps its
  # nodes; a block that needs one of them for a value is none. A read at
  # either end of a field that no node of the block uses stays outside,
  # such as that of the object which a call after the block is made on.
  defp step(block, layer, steps, raw) do
    around = for s <- steps, s["nodes"] -- block.nodes != [], i <- s["nodes"], do: i
    nodes = trim(block.nodes -- around, raw)
    step = %{"layer" => layer, "kind" => "creation", "nodes" => nodes, "parts" => block.parts}

    more =
      for {key, value} <- [{"type", block.type}, {"result", block.result}, {"copy", block.copy}],
          value not in [nil, false],
          into: %{},
          do: {key, value}

    if called(block.parts) -- nodes == [], do: [Map.merge(step, more)], else: []
  end

  defp trim(nodes, raw) do
    used = for i <- nodes, v <- values(elem(raw, i)), f <- fields(v), do: f
    unused? = &(elem(raw, &1)["kind"] == "read" and elem(raw, &1)["field"] not in used)

    nodes
    |> Enum.drop_while(unused?)
    |> Enum.reverse()
    |> Enum.drop_while(unused?)
    |> Enum.reverse()
  end

  defp blocks(nodes, edges, roles, skip) do
    raw = List.to_tuple(nodes)
    count = tuple_size(raw)
    succs = Enum.group_by(edges, & &1["from"], &{&1["to"], &1["guard"]})
    preds = Enum.group_by(edges, & &1["to"], & &1["from"])
    ctx = %{raw: raw, roles: roles, succs: succs, preds: preds, skip: skip}

    objects = objects(ctx, count)
    owners = owners(ctx, count)

    objects
    |> Enum.flat_map(fn {object, members} -> segments(object, members, owners, ctx) end)
    |> Enum.sort_by(&hd(&1.nodes))
    |> apart()
  end

  # Blocks that share no node: where two would (an object's setter that
  # gives its result to another's), the first one stays.
  defp apart(blocks) do
    blocks
    |> Enum.reduce({[], MapSet.new()}, fn block, {kept, taken} ->
      if Enum.any?(block.nodes, &MapSet.member?(taken, &1)),
        do: {kept, taken},
        else: {[block | kept], MapSet.union(taken, MapSet.new(block.nodes))}
    end)
    |> elem(0)
    |> Enum.reverse()
  end

  # ---- Objects ----

  # The members of each object: its start (the call or creation that made
  # it), its setters and the call that builds it, sorted.
  defp objects(ctx, count) do
    for i <- 0..(count - 1)//1, member = member(ctx, i), reduce: %{} do
      acc -> Map.update(acc, elem(member, 0), [elem(member, 1)], &[elem(member, 1) | &1])
    end
    |> Enum.map(fn {object, members} -> {object, with_start(object, Enum.sort(members), ctx)} end)
    |> Enum.sort_by(fn {_object, members} -> hd(members) end)
  end

  defp member(ctx, i) do
    case ctx.roles[i] do
      nil -> nil
      {:fields, _} -> {{:node, i}, i}
      role -> with o when o != nil <- object(ctx, target(role, elem(ctx.raw, i)), 0), do: {o, i}
    end
  end

  # The value a node with a role works on.
  defp target({:part, slot, _, _}, n), do: n |> Map.get("from") |> List.wrap() |> Enum.at(slot)
  defp target(_role, n), do: n["on"]

  # The object a value is: the node that made it, past fluent setters.
  defp object(_ctx, _value, depth) when depth > @max_depth, do: nil
  defp object(_ctx, nil, _depth), do: nil

  defp object(ctx, %{"node" => j} = value, depth) when is_integer(j) do
    case ctx.roles[j] do
      {kind, _} when kind in [:set, :add, :with] -> object(ctx, elem(ctx.raw, j)["on"], depth + 1)
      {:fields, _} -> {:node, j}
      nil -> {:node, j}
      _ -> {:value, value}
    end
  end

  defp object(_ctx, value, _depth), do: {:value, value}

  defp with_start({:node, j}, members, ctx) do
    if elem(ctx.raw, j)["kind"] in ["call", "create"] and j < hd(members),
      do: [j | members],
      else: members
  end

  defp with_start(_object, members, _ctx), do: members

  # ---- What feeds which step ----

  # For each node whose result only goes into steps: the step it feeds
  # (`{:step, node}`), or `:shared` if it feeds several. Worked out
  # from the last node back, so that a call feeding a call takes its
  # owner.
  defp owners(ctx, count) do
    users = users(ctx, count)

    Enum.reduce((count - 1)..0//-1, %{}, fn c, owners ->
      case owner(Map.get(users, c, []), owners, ctx) do
        nil -> owners
        owner -> Map.put(owners, c, owner)
      end
    end)
  end

  # Who uses the result of each node: `{user, slot}`, slot `:on` for the
  # object a call is made on, else the argument's position.
  defp users(ctx, count) do
    for u <- 0..(count - 1)//1,
        n = elem(ctx.raw, u),
        {slot, value} <- [{:on, n["on"]} | Enum.with_index(List.wrap(n["from"]), &{&2, &1})],
        c <- refs(value, 0),
        reduce: %{} do
      acc -> Map.update(acc, c, [{u, slot}], &(&1 ++ [{u, slot}]))
    end
  end

  # The nodes whose results a value is made of.
  defp refs(_value, depth) when depth > @max_depth, do: []
  defp refs(%{"node" => j}, _depth) when is_integer(j), do: [j]
  defp refs(%{"of" => v}, depth), do: refs(v, depth + 1)

  defp refs(%{"computed" => vs}, depth) when is_list(vs),
    do: Enum.flat_map(vs, &refs(&1, depth + 1))

  defp refs(%{"one_of" => vs}, depth) when is_list(vs),
    do: Enum.flat_map(vs, &refs(&1, depth + 1))

  defp refs(_value, _depth), do: []

  defp owner([], _owners, _ctx), do: nil

  defp owner(users, owners, ctx) do
    found = users |> Enum.map(&user_owner(&1, owners, ctx)) |> Enum.uniq()

    cond do
      nil in found -> nil
      match?([_], found) -> hd(found)
      true -> :shared
    end
  end

  defp user_owner({u, slot}, owners, ctx) do
    case {ctx.roles[u], slot} do
      {{kind, _}, k} when kind in [:set, :add, :with] and is_integer(k) -> {:step, {u, :all}}
      {{:fields, _}, k} when is_integer(k) -> {:step, {u, k}}
      {{:part, k, _, _}, k} -> nil
      {{:part, _, _, _}, k} when is_integer(k) -> {:step, {u, :all}}
      {role, :on} when role != nil -> nil
      _ -> Map.get(owners, u)
    end
  end

  # ---- Blocks ----

  # Splits the range of an object's members at each node that does not
  # belong to the creation, and makes a block of each part that is one.
  defp segments(object, members, owners, ctx) do
    steps = MapSet.new(for m <- members, step?(ctx.roles[m]), do: m)
    info = %{object: object, members: MapSet.new(members), steps: steps, owners: owners}
    info = Map.put(info, :loops, loops(info, ctx))
    first = earliest(hd(members), info, ctx)

    first..closing(List.last(members), info, ctx)//1
    |> Enum.chunk_while([], &chunk(&1, &2, info, ctx), &{:cont, Enum.reverse(&1), []})
    |> Enum.filter(&(&1 != []))
    |> Enum.flat_map(&block(&1, info, ctx))
  end

  # The last node of a block: its last member, or a merge right after it
  # that closes a condition in it, or the calls right after it that feed
  # its steps (the arguments of a constructor follow its creation).
  defp closing(i, info, ctx) do
    j = i + 1

    if j < tuple_size(ctx.raw) and
         ((elem(ctx.raw, j)["kind"] == "merge" and Map.get(ctx.preds, j, []) |> Enum.member?(i)) or
            (owned_by?(Map.get(info.owners, j), info.steps) or
               (MapSet.member?(ctx.skip, j) and feeds_later?(j, info, ctx)))),
       do: closing(j, info, ctx),
       else: i
  end

  # Whether nodes sorted out by the diagram lead from `j` to a call that
  # feeds a step.
  defp feeds_later?(j, info, ctx) do
    k = j + 1

    k < tuple_size(ctx.raw) and
      (owned_by?(Map.get(info.owners, k), info.steps) or
         (MapSet.member?(ctx.skip, k) and feeds_later?(k, info, ctx)))
  end

  defp step?({kind, _}) when kind in [:set, :add, :with], do: true
  defp step?({:fields, [_ | _]}), do: true
  defp step?({:part, _, _, _}), do: true
  defp step?(_role), do: false

  defp built?(role), do: role == :build or match?({:with, _}, role)

  # The first node of a block: its first member, or the calls right
  # before it that feed steps of the object.
  defp earliest(i, info, ctx) do
    j = i - 1

    if j >= 0 and (owned_by?(Map.get(info.owners, j), info.steps) or MapSet.member?(ctx.skip, j)),
      do: earliest(j, info, ctx),
      else: i
  end

  defp owned_by?({:step, {s, _}}, steps), do: MapSet.member?(steps, s)
  defp owned_by?(_owner, _steps), do: false

  # Nodes that belong to the creation go into the current part; any other
  # ends it. A part also ends at a node with an edge from outside.
  defp chunk(i, acc, info, ctx) do
    cond do
      not belongs?(i, info, ctx) -> {:cont, Enum.reverse(acc), []}
      acc != [] and entered_from_outside?(i, acc, info, ctx) -> {:cont, Enum.reverse(acc), [i]}
      true -> {:cont, [i | acc]}
    end
  end

  defp belongs?(i, info, ctx) do
    MapSet.member?(info.members, i) or MapSet.member?(ctx.skip, i) or
      elem(ctx.raw, i)["kind"] in ["decision", "merge"] or
      Map.get(info.owners, i) == :shared or owned_by?(Map.get(info.owners, i), info.steps) or
      condition_call?(i, info, ctx)
  end

  # The head of a loop that adds to an attribute is also entered from its
  # body.
  defp entered_from_outside?(i, acc, info, ctx) do
    body =
      case Map.get(info.loops, i) do
        %{nodes: nodes} -> nodes
        nil -> MapSet.new()
      end

    Enum.any?(
      Map.get(ctx.preds, i, []),
      &(&1 not in acc and &1 != i and not MapSet.member?(body, &1))
    )
  end

  # A call whose result nothing uses, right before a condition (or before
  # another such call): what the condition tests.
  defp condition_call?(i, info, ctx) do
    elem(ctx.raw, i)["kind"] == "call" and not Map.has_key?(info.owners, i) and
      case Map.get(ctx.succs, i, []) do
        [{j, _}] -> elem(ctx.raw, j)["kind"] == "decision" or tested_with?(j, ctx)
        _ -> false
      end
  end

  # Whether the condition after call `i` only chooses a value: both its
  # branches go straight to the same merge.
  defp ternary?(_i, _ctx, depth) when depth > @max_depth, do: false

  defp ternary?(i, ctx, depth) do
    case Map.get(ctx.succs, i, []) do
      [{j, _}] ->
        if elem(ctx.raw, j)["kind"] == "decision",
          do: match?([_], ctx.succs |> Map.get(j, []) |> Enum.map(&elem(&1, 0)) |> Enum.uniq()),
          else: ternary?(j, ctx, depth + 1)

      _ ->
        false
    end
  end

  defp tested_with?(j, ctx) do
    elem(ctx.raw, j)["kind"] == "call" and
      match?([{_, _}], Map.get(ctx.succs, j, [])) and
      ctx.succs[j] |> hd() |> elem(0) |> then(&(elem(ctx.raw, &1)["kind"] == "decision"))
  end

  # A block of the nodes `range`, if they form one: entered at the first
  # node, left at the last, with enough steps.
  defp block(range, info, ctx) do
    set = MapSet.new(range)

    with true <- closed?(range, set, ctx),
         {parts, []} <- parts(range, set, info, ctx),
         true <- Enum.all?(called(parts), &MapSet.member?(set, &1)),
         true <- enough?(parts, range, info, ctx) do
      {type, result} = type(range, info, ctx)
      copy = copy?(info.object, ctx) or Enum.any?(range, &match?({:with, _}, ctx.roles[&1]))
      [%{parts: parts, nodes: range, type: type, result: result, copy: copy}]
    else
      _ -> []
    end
  end

  defp closed?(range, set, ctx) do
    last = List.last(range)

    Enum.all?(range, fn i ->
      (i == hd(range) or Enum.all?(Map.get(ctx.preds, i, []), &MapSet.member?(set, &1))) and
        (i == last or Enum.all?(Map.get(ctx.succs, i, []), &MapSet.member?(set, elem(&1, 0))))
    end)
  end

  # The calls the steps of parts hold.
  defp called(parts) do
    Enum.flat_map(parts, fn
      %{"calls" => calls} -> calls
      %{"body" => items} -> for %{"call" => c} <- items, do: c
      %{"branches" => branches} -> Enum.flat_map(branches, &called(&1["parts"]))
      _ -> []
    end)
  end

  defp enough?(parts, range, info, ctx) do
    steps = count_steps(parts)
    built? = Enum.any?(range, &(built?(ctx.roles[&1]) and MapSet.member?(info.members, &1)))
    steps >= 2 or (steps == 1 and built?)
  end

  defp count_steps(parts) do
    Enum.reduce(parts, 0, fn
      %{"name" => _}, n -> n + 1
      %{"branches" => branches}, n -> n + Enum.sum(for b <- branches, do: count_steps(b["parts"]))
      _, n -> n
    end)
  end

  # The parts of the nodes `range`, in order, and what is left of the
  # range (nothing, if it all fits).
  defp parts([], _set, _info, _ctx), do: {[], []}

  defp parts([i | rest] = range, set, info, ctx) do
    case {Map.get(info.loops, i), elem(ctx.raw, i)["kind"]} do
      {%{} = loop, _} -> loop_part(loop, range, set, info, ctx)
      {nil, "decision"} -> guard(i, rest, set, info, ctx)
      {nil, "merge"} -> {[], range}
      _ -> plain(i, rest, set, info, ctx)
    end
  end

  # A loop that adds to an attribute, from the merge before its head.
  defp loop_part(loop, range, set, info, ctx) do
    if Enum.all?(loop.nodes, &MapSet.member?(set, &1)) do
      {more, left} =
        range |> Enum.drop_while(&MapSet.member?(loop.nodes, &1)) |> parts(set, info, ctx)

      part = %{
        "head" => loop.decision,
        "node" => loop.step,
        "name" => loop.attribute,
        "body" => loop.items
      }

      {[part | more], left}
    else
      {[], range}
    end
  end

  # A call that feeds a step outside the range ends what fits.
  defp plain(i, rest, set, info, ctx) do
    case Map.get(info.owners, i) do
      {:step, {s, _}} ->
        if MapSet.member?(set, s), do: fits(i, rest, set, info, ctx), else: {[], [i | rest]}

      _ ->
        fits(i, rest, set, info, ctx)
    end
  end

  defp fits(i, rest, set, info, ctx) do
    part =
      cond do
        MapSet.member?(info.steps, i) -> steps_of(i, info, ctx)
        Map.get(info.owners, i) == :shared -> [%{"call" => i}]
        condition_call?(i, info, ctx) and not ternary?(i, ctx, 0) -> [%{"call" => i}]
        true -> []
      end

    {more, left} = parts(rest, set, info, ctx)
    {part ++ more, left}
  end

  # The steps of a node, with the calls that feed each: a setter's value
  # is its last argument (`put(key, value)`), each argument of a
  # constructor goes into its own attribute, and a routine that sets
  # attributes is called in its step.
  defp steps_of(i, info, ctx) do
    case ctx.roles[i] do
      {:fields, names} ->
        for {name, k} <- Enum.with_index(names),
            do: set(i, name, k, feeders(i, k, info), %{})

      {:part, _, names, adds?} ->
        [set(i, Enum.join(names, ", "), nil, feeders(i, :all, info) ++ [i], adds(adds?))]

      {kind, name} ->
        {tested, chosen_by} = tested_before(i, ctx)
        slot = max(length(List.wrap(elem(ctx.raw, i)["from"])) - 1, 0)
        calls = Enum.sort(feeders(i, :all, info) ++ tested)
        [set(i, name, slot, calls, Map.merge(adds(kind == :add), chosen_by))]
    end
  end

  defp set(i, name, slot, calls, more) do
    part = Map.merge(%{"node" => i, "name" => name}, more)
    part = if slot, do: Map.put(part, "argument", slot), else: part
    if calls == [], do: part, else: Map.put(part, "calls", calls)
  end

  defp adds(true), do: %{"adds" => true}
  defp adds(false), do: %{}

  # The calls that feed argument `slot` of node `i` (`:all` for any).
  defp feeders(i, slot, info),
    do: for({c, {:step, {^i, ^slot}}} <- info.owners, do: c) |> Enum.sort()

  # The calls a ternary right before step `i` tests, and its decision.
  defp tested_before(i, ctx) do
    with [m] <- Map.get(ctx.preds, i),
         "merge" <- elem(ctx.raw, m)["kind"],
         [d] <- m |> then(&Map.get(ctx.preds, &1, [])) |> Enum.uniq(),
         %{"kind" => "decision"} <- elem(ctx.raw, d) do
      {condition_calls(d, ctx, []), %{"chosen_by" => d}}
    else
      _ -> {[], %{}}
    end
  end

  defp condition_calls(j, ctx, acc) do
    case Map.get(ctx.preds, j, []) do
      [p] ->
        if elem(ctx.raw, p)["kind"] == "call" and condition?(p, ctx),
          do: condition_calls(p, ctx, [p | acc]),
          else: acc

      _ ->
        acc
    end
  end

  defp condition?(p, ctx), do: not Enum.any?(ctx.raw |> Tuple.to_list(), &(p in refs_of(&1)))

  defp refs_of(n), do: n |> values() |> Enum.flat_map(&refs(&1, 0))

  defp values(n), do: [n["on"] | List.wrap(n["from"])]

  # The fields that a value is read from.
  defp fields(%{"field" => f, "of" => v}), do: [f | fields(v)]
  defp fields(%{"static" => f}), do: [f |> String.split("#") |> List.last()]
  defp fields(%{"computed" => vs}), do: Enum.flat_map(vs, &fields/1)
  defp fields(%{"one_of" => vs}), do: Enum.flat_map(vs, &fields/1)
  defp fields(_value), do: []

  # A condition: both branches up to the merge where they meet. A ternary
  # (both branches empty) leaves its condition to the step after it.
  defp guard(d, rest, set, info, ctx) do
    branches = Map.get(ctx.succs, d, [])
    merge = Enum.find(rest, &(elem(ctx.raw, &1)["kind"] == "merge"))

    if merge != nil and length(branches) == 2 and
         Enum.all?(branches, fn {i, guard} -> guard != nil and MapSet.member?(set, i) end) do
      inside = Enum.take_while(rest, &(&1 != merge))
      after_merge = Enum.drop_while(rest, &(&1 != merge)) |> tl()
      {more, left} = parts(after_merge, set, info, ctx)

      case branch_parts(branches, inside, merge, set, info, ctx) do
        :ternary -> {more, left}
        {:ok, parts} -> {[%{"decision" => d, "branches" => parts} | more], left}
        :error -> {[], [d | rest]}
      end
    else
      {[], [d | rest]}
    end
  end

  defp branch_parts(branches, inside, merge, set, info, ctx) do
    walked =
      branches
      |> Enum.sort_by(fn {_, g} -> if g == "false", do: 1, else: 0 end)
      |> Enum.map(fn {start, g} -> {g, walk(start, merge, ctx, [])} end)

    cond do
      Enum.any?(walked, &(elem(&1, 1) == :error)) ->
        :error

      Enum.all?(walked, &(elem(&1, 1) == [])) ->
        :ternary

      walked |> Enum.flat_map(&elem(&1, 1)) |> Enum.sort() != inside ->
        :error

      true ->
        whole(for {g, nodes} <- walked, do: {g, parts(nodes, set, info, ctx)})
    end
  end

  # The parts of each branch, if each fits whole.
  defp whole(branches) do
    if Enum.all?(branches, fn {_, {_, left}} -> left == [] end),
      do: {:ok, for({g, {ps, _}} <- branches, do: %{"guard" => g, "parts" => ps})},
      else: :error
  end

  # The nodes of a branch from `i` to the merge, if it runs straight.
  defp walk(merge, merge, _ctx, acc), do: Enum.reverse(acc)

  defp walk(i, merge, ctx, acc) do
    case Map.get(ctx.succs, i, []) do
      [{j, _}] when length(acc) < @max_depth -> walk(j, merge, ctx, [i | acc])
      _ -> :error
    end
  end

  # ---- Loops that add to an attribute ----

  # The loops over elements (a decision with `for_each`) whose body only
  # adds an element to an attribute of the object, by the merge before
  # their head: `%{merge, decision, step, attribute, items, nodes}`, the
  # nodes from the merge to the step, which follow one another.
  defp loops(info, ctx) do
    for d <- 0..(tuple_size(ctx.raw) - 1)//1,
        match?(%{"kind" => "decision", "for_each" => %{}}, elem(ctx.raw, d)),
        loop = creation_loop(d, info, ctx),
        loop != nil,
        into: %{},
        do: {loop.merge, loop}
  end

  defp creation_loop(d, info, ctx) do
    succs = Map.get(ctx.succs, d, [])

    with [{t, "true"}] <- Enum.filter(succs, &(elem(&1, 1) == "true")),
         [{e, "false"}] <- Enum.filter(succs, &(elem(&1, 1) == "false")),
         {:ok, items, s, m} <- body(t, d, info, ctx, []),
         {:add, attribute} <- ctx.roles[s],
         true <- e > s and head?(m, d, ctx),
         loop = %{merge: m, decision: d, step: s, attribute: attribute, items: items},
         true <- Enum.all?(m..s//1, &loop_node?(&1, loop, info, ctx)) do
      Map.put(loop, :nodes, MapSet.new(m..s//1))
    else
      _ -> nil
    end
  end

  # The body of a loop from node `i` on, up to the step that adds to the
  # object and goes back to the merge before the head `d`.
  defp body(_i, _d, _info, _ctx, acc) when length(acc) > @max_depth, do: :error

  defp body(i, d, info, ctx, acc) do
    n = elem(ctx.raw, i)
    succs = Map.get(ctx.succs, i, [])

    cond do
      MapSet.member?(info.members, i) ->
        last(i, succs, d, acc)

      n["kind"] == "decision" and not is_map(n["for_each"]) ->
        test(i, succs, d, info, ctx, acc)

      match?([_], succs) and MapSet.member?(ctx.skip, i) ->
        body(next(succs), d, info, ctx, acc)

      match?([_], succs) and n["kind"] == "call" ->
        body(next(succs), d, info, ctx, [%{"call" => i} | acc])

      true ->
        :error
    end
  end

  defp next([{j, _}]), do: j

  defp last(i, [{m, _}], d, acc) when m < d, do: {:ok, Enum.reverse(acc), i, m}
  defp last(_i, _succs, _d, _acc), do: :error

  # A condition that goes back to the head with one guard, on in the body
  # with the other.
  defp test(i, succs, d, info, ctx, acc) do
    case Enum.split_with(succs, &(elem(&1, 0) < d)) do
      {[{_, back}], [{j, on}]} when is_binary(back) and is_binary(on) ->
        body(j, d, info, ctx, [%{"decision" => i, "on" => on, "back" => back} | acc])

      _ ->
        :error
    end
  end

  # Whether the merge `m` leads to the head `d` past nodes sorted out.
  defp head?(m, d, ctx),
    do: elem(ctx.raw, m)["kind"] == "merge" and walks_to?(m, d, ctx, 0)

  defp walks_to?(j, d, ctx, depth) do
    depth < @max_depth and
      case Map.get(ctx.succs, j, []) do
        [{^d, _}] -> true
        [{k, _}] -> MapSet.member?(ctx.skip, k) and walks_to?(k, d, ctx, depth + 1)
        _ -> false
      end
  end

  # Whether node `k` between the merge and the step belongs to the loop:
  # its head, a node sorted out, a call that computes the element or that
  # a condition tests, or a condition that goes back to the merge.
  defp loop_node?(k, loop, info, ctx) do
    cond do
      k in [loop.merge, loop.decision, loop.step] -> true
      MapSet.member?(ctx.skip, k) -> true
      %{"call" => k} in loop.items -> body_call?(k, loop.step, info, ctx)
      true -> Enum.any?(loop.items, &match?(%{"decision" => ^k}, &1)) and back?(k, loop, ctx)
    end
  end

  defp body_call?(k, s, info, ctx),
    do: Map.get(info.owners, k) == {:step, {s, :all}} or condition_call?(k, info, ctx)

  defp back?(k, loop, ctx),
    do: Enum.any?(Map.get(ctx.succs, k, []), &(elem(&1, 0) == loop.merge))

  # The class of the object: what the build call returns, else the class
  # created, else what the start returns (for a nested builder, the class
  # it builds), else the class of its setters.
  defp type(range, info, ctx) do
    built =
      range
      |> Enum.filter(&(MapSet.member?(info.members, &1) and built?(ctx.roles[&1])))
      |> List.last()

    cond do
      built -> built |> then(&returns(elem(ctx.raw, &1)["method"])) |> then(&{&1, &1})
      match?({:node, _}, info.object) -> made(elem(ctx.raw, elem(info.object, 1)))
      true -> {range |> Enum.find_value(&setter_class(&1, info, ctx)) |> built(), nil}
    end
  end

  # The class of a setter of the object, for an object the method is
  # given: what it sets.
  defp setter_class(i, info, ctx) do
    with true <- MapSet.member?(info.steps, i),
         %{"kind" => "call", "method" => key} when is_binary(key) <- elem(ctx.raw, i),
         [class, _] <- String.split(key, "#", parts: 2),
         do: class,
         else: (_ -> nil)
  end

  defp made(%{"kind" => "create", "class" => class}), do: {class, class}
  defp made(%{"kind" => "call", "method" => key}), do: {key |> returns() |> built(), returns(key)}
  defp made(_node), do: {nil, nil}

  defp returns(key) when is_binary(key) do
    case Regex.run(~r/\)L([^;]+);$/, key) do
      [_, name] -> String.replace(name, "/", ".")
      _ -> nil
    end
  end

  defp returns(_key), do: nil

  # The class a nested builder builds: its outer class (`X$Builder`,
  # `X$XBuilder`).
  defp built(nil), do: nil

  defp built(class) do
    case String.split(class, "$") do
      [outer, inner] -> if String.ends_with?(inner, "Builder"), do: outer, else: class
      _ -> class
    end
  end

  defp copy?({:node, j}, ctx),
    do: elem(ctx.raw, j)["method"] |> to_string() |> String.contains?("#toBuilder(")

  defp copy?(_object, _ctx), do: false
end
