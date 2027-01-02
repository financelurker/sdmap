# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapLifecycle.Code do
  @moduledoc """
  What a function does with stored data, step by step: each node of its code
  is visited once, after all that come before it, with what holds on any way
  there (`SdmapLifecycle.State`). A call puts in what the called
  function does, which is known before.

  Where the code cannot be followed so, the result says why
  (`SdmapLifecycle.Plan`), and what `SdmapLifecycle.Loose` has found counts.
  """

  alias SdmapLifecycle.{Answer, Loose, Model, Plan, Saving, State, Table, Value}
  alias SdmapReach.Origins

  # The fields and records that a function may touch before it is too much.
  @max_fields 32
  @few_fields 8
  @none MapSet.new()
  @null {:constant, "null"}

  @typep access :: {String.t(), [String.t()]}
  @typep place :: {String.t(), non_neg_integer() | nil}

  @typedoc """
  `state` is what holds where the function returns, nil if it never does, and
  `value` what it returns. `kept` has the accesses that it may have made
  before an exception, each with the place, and whether what it wrote stays:
  not behind a transaction. A write of an object that the function gets has
  that, and how it was saved: the caller knows more of it.
  """
  @type result :: %{
          state: State.t() | nil,
          value: Value.t(),
          rejects?: boolean(),
          kept: %{
            (access() | {{term(), String.t()}, [String.t()]}) => {place(), boolean(), map() | nil}
          }
        }

  @typedoc """
  What a function saves by its calls, by the called one: whether that creates or
  updates the record of the object that it gets, or `:either`.
  """
  @type saves :: %{String.t() => String.t() | :either}

  @doc """
  What a function does, or why that is not known, and what it saves. `known` has the
  results of the functions that it calls, `loose` what these do in any order.
  """
  @spec run(
          Plan.t(),
          %{String.t() => result() | {:open, State.why()}},
          %{term() => Loose.t()},
          Model.t()
        ) ::
          {result() | {:open, State.why()}, saves()}
  def run(%{hinders: {"no_code", _}} = plan, _known, loose, model) do
    accesses = Map.get(model.accesses, plan.id, [])
    value = &Value.read(&1, %{}, plan.class, model)

    {state, value} =
      for access <- accesses, reduce: {%State{}, :unknown} do
        {nil, last} ->
          {nil, last}

        {state, last} ->
          {state, returned} =
            Saving.access(state, access, value, 0, {"object", {plan.method, nil}}, model)

          {state, if(returned == :unknown, do: last, else: returned)}
      end

    result = %{
      state: state,
      value: value,
      rejects?: false,
      kept: %{},
      failed: nil,
      answers: {state, nil}
    }

    {beside(result, %{plan: plan, loose: loose, model: model}), %{}}
  end

  def run(%{hinders: {reason, line}} = plan, _known, _loose, _model),
    do: {{:open, {reason, {plan.method, line}}}, %{}}

  def run(plan, known, loose, model) do
    nodes = Map.new(plan.nodes)
    accesses = Map.get(model.accesses, plan.id, [])

    ctx = %{
      plan: plan,
      nodes: nodes,
      known: known,
      loose: loose,
      model: model,
      at: at(accesses),
      parts: parts(plan, known, loose, model)
    }

    ctx = Map.merge(ctx, %{empty: empty(ctx), undone: undone(plan, accesses, loose, model)})

    walk = %{
      into: %{0 => [%State{}]},
      values: %{},
      returns: [],
      failing: %{},
      failed: [],
      rejected: [],
      kept: %{},
      saves: %{},
      wide: nil
    }

    walk =
      if Enum.any?(accesses, &(&1.nodes == [])), do: %{walk | wide: {"calls", nil}}, else: walk

    walk = walk |> ways(ctx) |> thrown_on(ctx) |> failed_ways(ctx)
    {done(walk, ctx), if(walk.wide, do: %{}, else: walk.saves)}
  end

  # What handlers do before they throw on, whatever was done before: apart from the ways
  # without an exception.
  defp thrown_on(%{wide: nil} = walk, %{plan: %{thrown_on: [first | _] = from}} = ctx) do
    loaded = for {_, {:found, row, _}} <- walk.values, into: MapSet.new(), do: row
    state = %{forgotten(%State{loaded: loaded}, first, ctx) | accesses: %{}}
    done = ways(%{walk | into: Map.new(from, &{&1, [state]}), returns: []}, ctx)
    %{done | returns: walk.returns, rejected: walk.rejected, failed: done.returns}
  end

  defp thrown_on(walk, _ctx), do: walk

  defp ways(walk, ctx) do
    Enum.reduce_while(ctx.plan.order, walk, fn i, walk ->
      case walk.wide do
        nil -> {:cont, visit(i, walk, ctx)}
        _ -> {:halt, walk}
      end
    end)
  end

  # The code that runs on after an error answer, once more and apart from the
  # ways without one: only these tell what surely runs.
  defp failed_ways(%{failing: failing} = walk, _ctx) when failing == %{}, do: walk

  defp failed_ways(walk, ctx) do
    failed = ways(%{walk | into: walk.failing, failing: nil, returns: []}, ctx)
    %{failed | returns: walk.returns, failed: failed.returns ++ walk.failed}
  end

  # What each block does, all found at once.
  defp parts(%{blocks: blocks}, _known, _loose, _model) when blocks == %{}, do: %{}

  defp parts(plan, known, loose, model) do
    block = for {i, {inside, _why}} <- plan.blocks, j <- inside, into: %{}, do: {j, i}
    Loose.parts(plan, loose, &returned(known[&1]), model, &block[&1])
  end

  @doc "What a function returns, as far as its result tells."
  @spec returned(result() | {:open, State.why()} | nil) :: Value.t() | nil
  def returned(%{value: value}), do: value
  def returned(_result), do: nil

  defp at(accesses),
    do: for(a <- accesses, i <- a.nodes, do: {i, a}) |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))

  defp done(%{wide: {reason, line}}, ctx), do: {:open, {reason, {ctx.plan.method, line}}}

  defp done(walk, ctx) do
    states = for {_, state, _} <- walk.returns, do: state
    {refused, ended} = Enum.split_with(states, & &1.failed)

    [state, ended, refused, failed] =
      for s <- [states, ended, refused, for({_, s, _} <- walk.failed, do: s)],
          do: State.join(s, :return, ctx.model)

    value = returned(walk.returns, state, ctx)
    [state, ended] = for s <- [state, ended], do: s && limited(s, Enum.reverse(walk.rejected))
    answers = {ended, State.join(for(s <- [refused, failed], s, do: s), :return, ctx.model)}
    kept = left(walk.kept, ctx)

    beside(
      %{
        state: state,
        value: value,
        rejects?: walk.rejected != [],
        kept: kept,
        failed: failed,
        answers: answers
      },
      ctx
    )
  end

  defp left(kept, _ctx) when kept == %{}, do: kept

  defp left(kept, ctx) do
    all? = ctx.plan.undoes? or Plan.undone?(ctx.plan.id, ctx.model)

    Map.new(kept, fn {{of, _kinds} = access, {place, stays?, saved}} ->
      {access, {place, stays? and not (all? or is_map_key(ctx.undone, dataset(of))), saved}}
    end)
  end

  defp dataset({_object, dataset}), do: dataset
  defp dataset(dataset), do: dataset

  # The datasets of which an exception undoes what the function writes, by itself or by calls.
  defp undone(plan, accesses, loose, model) do
    called =
      for step <- plan.undone,
          {dataset, _} <- Map.get(loose, step, %Loose{}).accesses,
          is_map_key(model.losable, dataset),
          do: dataset

    own = for a <- accesses, a.undone?, do: a.dataset
    Map.new(own ++ called, &{&1, true})
  end

  # Where the function may as well throw as return, for all that is known of
  # what was before, it asks for something that the map does not tell.
  defp limited(state, rejected) do
    place = Enum.find_value(rejected, fn {before, at} -> State.meet?(before, state) && at end)
    reason = if state.cut, do: "size", else: "condition"
    if place, do: %{state | limits: state.limits || {reason, place}}, else: state
  end

  # With the code that runs in or round the function at some time, such as a
  # lambda, an aspect or a callback. If that may change what the function
  # goes on with, the order counts, and the map does not tell it.
  defp beside(result, ctx) do
    why = {"calls", {ctx.plan.method, nil}}

    loose =
      for step <- ctx.plan.rest, loose = ctx.loose[step], not Loose.none?(loose), do: loose

    cond do
      loose == [] or result.state == nil ->
        result

      Enum.any?(loose, &meets?(&1, result.state, ctx.model)) ->
        {:open, why}

      true ->
        all = fn s -> s && Enum.reduce(loose, s, &loosely(&2, &1, why, :beside, ctx.model)) end
        {ended, refused} = result.answers

        %{
          result
          | state: all.(result.state),
            failed: all.(result.failed),
            answers: {all.(ended), all.(refused)},
            rejects?: result.rejects? or Enum.any?(loose, & &1.rejects?)
        }
    end
  end

  defp meets?(loose, state, model) do
    datasets = for {dataset, _} <- Map.keys(state.accesses), into: MapSet.new(), do: dataset
    datasets = for {_, dataset} <- Map.keys(state.later), into: datasets, do: dataset
    fields = for {_, field} <- Map.keys(state.memory), into: MapSet.new(), do: field
    fields = for d <- datasets, field <- Map.get(model.followed, d, []), into: fields, do: field

    Enum.any?(loose.fields, fn {field, {_, set}} -> set != [] and field in fields end) or
      Enum.any?(loose.accesses, fn {dataset, kinds} ->
        kinds != ["read"] and dataset in datasets
      end)
  end

  # The one value that the function returns on each way, as the state has it, or which one
  # it returns when.
  defp returned(returns, state, ctx) do
    case returns |> Enum.map(&elem(&1, 2)) |> Enum.uniq() do
      [{:field, object, field, tag} = value] when state != nil ->
        if elem(State.field(state, object, field, ctx.model), 1) == tag, do: value, else: :unknown

      [value] ->
        value

      _ ->
        entries =
          for {_, state, value} <- returns,
              reached = Answer.reached(state),
              {value, asked} <- entries(value),
              do: {value, asked ++ reached}

        Answer.new(entries)
    end
  end

  defp entries({:answer, entries}), do: entries
  defp entries(value), do: [{value, []}]

  # ---- Steps ----

  defp visit(i, walk, ctx) do
    {states, into} = Map.pop(walk.into, i, [])
    walk = %{walk | into: into}

    case states |> Enum.reverse() |> State.join(i, ctx.model) do
      nil ->
        walk

      state ->
        held = map_size(state.memory) + map_size(state.data)
        # Past the limit, only what the next steps need.
        large? =
          if state.forgotten,
            do: held > @few_fields,
            else: held + map_size(state.strayed) > 2 * @max_fields

        state = if large?, do: forgotten(state, i, ctx), else: state

        if block = ctx.plan.blocks[i],
          do: block(block, i, state, walk, ctx),
          else: step(ctx.nodes[i], i, settled(state, i, called(i, ctx), ctx), walk, ctx)
    end
  end

  # Without the values, of which there are too many: any that the function sets may be there.
  # The objects of records stay, also where the code then deletes these.
  defp forgotten(state, i, ctx) do
    why = {"size", place(ctx.nodes[i], ctx)}
    first? = not state.forgotten

    held =
      for {_, {_, _} = field} <- Map.keys(state.memory), into: %{}, do: {field, {[], [:unknown]}}

    state = %{state | memory: %{}, data: %{}, records: %{}, forgotten: true}

    if first? do
      all = Map.update!(loose(ctx.plan.id, ctx), :fields, &Map.merge(held, &1))
      any = loosely(%{state | strayed: %{}, stirred: %{}}, all, why, i, ctx.model)
      # What it does comes at its own steps.
      %{any | accesses: state.accesses, open: any.open || why}
    else
      state
    end
  end

  # What a loop does, or code whose exceptions are caught: any of it, in any
  # order, or nothing.
  defp block({inside, {reason, line}} = block, i, state, walk, ctx) do
    loose = Map.get(ctx.parts, i, %Loose{})
    nodes = for j <- inside, do: {j, ctx.nodes[j]}

    state = settled(state, i, loose, ctx)
    now = in_block(loose, {reason, {ctx.plan.method, line}}, i, nodes, state, walk, ctx)
    unknown = fn _parameter -> :unknown end

    walk =
      Enum.reduce(nodes, walk, fn {j, node}, walk ->
        saves(walk, ctx.plan.calls[j], j, state, unknown, node, ctx)
      end)

    ways = Map.get(ctx.plan.ways, i, [])
    walk = if ways == [], do: keep(walk, now, nil), else: walk
    walk = if loose.rejects?, do: thrown(walk, block, loose, state, now, ctx), else: walk
    {caught, ways} = Enum.split_with(ways, &is_map_key(ctx.plan.handlers, &1["to"]))
    walk |> onward(ways, now) |> onward(caught, caught(now, state, inside, ctx))
  end

  # What a handler finds: only what another step came after was surely written before.
  defp caught(now, before, inside, ctx) do
    earlier = for {{dataset, kinds}, _} <- before.accesses, kinds != ["read"], do: dataset
    later = for {_, dataset} <- Map.keys(before.later), do: dataset
    kept = MapSet.new(earlier ++ later ++ Enum.flat_map(inside, &kept_at(&1, ctx)))

    for j <- inside, dataset <- written(j, ctx), dataset not in kept, reduce: now do
      now -> put_in(now.wrote[dataset], @none)
    end
  end

  # What a node of a block wrote where an exception may come after: at another one, or in what it calls.
  defp kept_at(j, ctx) do
    with false <- is_map_key(ctx.plan.followed, j),
         {:one, callee} <- ctx.plan.calls[j],
         %{kept: kept} <- ctx.known[callee] do
      for {{of, _kinds}, {_place, true, _saved}} <- kept, do: dataset(of)
    else
      followed? -> if followed? == true, do: written(j, ctx), else: []
    end
  end

  defp thrown(walk, {inside, {reason, line}}, loose, state, now, ctx) do
    at = Enum.find_value(inside, &(ctx.nodes[&1]["kind"] == "throw" && ctx.nodes[&1]["line"]))
    place = {ctx.plan.method, at || line}
    # Which of it comes before an exception, only a loop tells.
    unsaid = if reason == "loop", do: [], else: loose.accesses
    unstored = for {dataset, _} <- unsaid, into: now.unstored, do: {dataset, true}
    walk |> keep(state, place) |> reject(%{now | unstored: unstored}, place)
  end

  defp in_block(loose, why, i, nodes, state, walk, ctx) do
    written = for {dataset, kinds} <- loose.accesses, kinds != ["read"], uniq: true, do: dataset
    objects = for {object, _} <- Map.keys(state.memory), uniq: true, do: object
    # It may store any object that is known, with what that holds.
    any = for dataset <- written, object <- objects, do: {dataset, object}
    given = for {dataset, i} <- loose.given, do: {dataset, {:param, i}}
    loose = Loose.union(loose, %Loose{fields: held(state, any ++ given, ctx.model)})
    state = loosely(state, loose, why, i, ctx.model)
    # A call there may have written and still have given nothing.
    state = for dataset <- written, reduce: state, do: (state -> wrote(state, dataset, :block))
    state = if written == [], do: state, else: %{state | open: state.open || why}

    for {j, %{"kind" => "call"} = node} when not is_map_key(ctx.plan.calls, j) <- nodes,
        reduce: state do
      state ->
        outside(node, state, read(node["on"], state, walk, ctx), given(node, walk, ctx), ctx)
    end
  end

  # The values that a dataset gets with these objects.
  defp held(state, saved, model) do
    for {dataset, object} <- Enum.uniq(saved),
        field <- Map.get(model.followed, dataset, []),
        reduce: %{} do
      fields ->
        Map.update(fields, field, {[], values(state, object, field, model)}, fn {[], values} ->
          {[], :ordsets.union(values, values(state, object, field, model))}
        end)
    end
  end

  # What the caller hands over holds what only the caller knows.
  defp values(state, object, field, model) do
    {table, _, _} = State.field(state, object, field, model)

    case object do
      {:param, i} -> table |> Table.map(&instead(&1, {:held, i})) |> Table.values()
      _ -> Table.values(table)
    end
  end

  defp instead(values, held), do: Enum.map(values, &if(&1 == :same, do: held, else: &1))

  defp onward(walk, ways, state) do
    for %{"to" => to} <- ways, reduce: walk do
      walk -> %{walk | into: Map.update(walk.into, to, [state], &[state | &1])}
    end
  end

  # Only the caller knows whether an object of it that was saved is the record that code
  # accesses after it: from here on, it may be any.
  defp settled(%{later: later} = state, _i, _loose, _ctx) when later == %{}, do: state

  defp settled(state, i, loose, ctx) do
    why = {"object", place(ctx.nodes[i], ctx)}
    own = for access <- Map.get(ctx.at, i, []), into: MapSet.new(), do: access.dataset
    datasets = for {dataset, _} <- loose.accesses, into: own, do: dataset

    for {{_, dataset} = key, saved} <- Enum.sort(state.later),
        dataset in datasets,
        reduce: state do
      state ->
        state = %{state | later: Map.delete(state.later, key)}
        tag = {:settled, i, key}
        now = Saving.unknown(state, dataset, saved.access.kinds, tag, why, ctx.model)

        now =
          for {field, table} <- saved.fields, set = Table.values(table) -- [:same], reduce: now do
            now -> State.put_loose(now, field, {[], set}, why)
          end

        if saved.sure?, do: now, else: State.join([state, now], i, ctx.model)
    end
  end

  defp step(%{"kind" => "throw"} = node, _i, state, walk, ctx),
    do: reject(walk, state, place(node, ctx))

  defp step(%{"kind" => "return"} = node, i, state, walk, ctx) do
    state = if node["outcome"] == "error", do: failed(state, node, ctx), else: state

    %{
      walk
      | returns: [{i, state, given_back(node, node["value"], state, walk, ctx)} | walk.returns]
    }
  end

  defp step(node, i, state, walk, ctx) do
    {state, value, walk} = act(node, i, state, walk, ctx)
    {state, value, walk} = accesses(state, value, i, node, walk, ctx)
    state = state |> named(value, node) |> wrote(i, ctx)
    walk = %{walk | values: Map.put(walk.values, i, value)}
    {state, walk} = passed(state, node["throws_if"], place(node, ctx), walk, ctx)

    {state, walk} = answered(state, node, i, walk, ctx)

    for edge <- if(state, do: Map.get(ctx.plan.ways, i, []), else: []),
        now = state |> asked(edge["when"], walk, ctx) |> without(ctx.empty[edge] || [], ctx),
        reduce: walk do
      walk -> onward(walk, [edge], now)
    end
  end

  # After an error answer, by the code itself, the code goes on apart.
  defp answered(%State{} = state, %{"outcome" => "error"} = node, i, %{failing: %{}} = walk, ctx),
    do: {nil, failing(walk, i, failed(state, node, ctx), ctx)}

  defp answered(state, _node, _i, walk, _ctx), do: {state, walk}

  # An open transaction does not store what comes before an error answer.
  defp failed(state, node, ctx),
    do: %{state | failed: place(node, ctx), unstored: Map.merge(ctx.undone, state.unstored)}

  # What a called function answers with an error, and goes on.
  defp failing(%{failing: %{}} = walk, i, %State{} = state, ctx) do
    for %{"to" => to} <- Map.get(ctx.plan.ways, i, []), reduce: walk do
      walk -> %{walk | failing: Map.update(walk.failing, to, [state], &[state | &1])}
    end
  end

  defp failing(walk, _i, _state, _ctx), do: walk

  defp named(%State{} = state, {:found, row, _}, node) when not is_map_key(node, "same_as"),
    do: State.name(state, row)

  defp named(state, _value, _node), do: state

  # A call that throws where a value is one of some.
  defp passed(nil, _test, _place, walk, _ctx), do: {nil, walk}
  defp passed(state, nil, _place, walk, _ctx), do: {state, walk}

  defp passed(state, test, place, walk, ctx) do
    thrown = asked(state, test, walk, ctx)
    walk = if thrown, do: reject(walk, thrown, place), else: walk
    {asked(state, opposite(test), walk, ctx), walk}
  end

  defp opposite(%{"in" => values} = test),
    do: test |> Map.delete("in") |> Map.put("not_in", values)

  defp opposite(%{"not_in" => values} = test),
    do: test |> Map.delete("not_in") |> Map.put("in", values)

  # What was read or written before an exception leaves the function, and where it does.
  defp reject(walk, state, place),
    do: walk |> keep(state, place) |> Map.update!(:rejected, &[{state, place} | &1])

  # What a called function throws, and for which values, its own result has,
  # if it ever returns.
  defp rejected(walk, state, place),
    do: walk |> keep(state, place) |> Map.update!(:rejected, &[{nil, place} | &1])

  defp keep(walk, state, place) do
    stays? = &(not is_map_key(state.unstored, &1) and state.wrote[&1] != @none)

    more =
      for {key, dataset, saved} <- kept_of(state),
          into: %{},
          do: {key, {place, stays?.(dataset), saved}}

    kept(walk, more)
  end

  # The calls that wrote to each dataset, as far as an exception may come after.
  defp wrote(state, _i, %{empty: empty}) when state == nil or empty == %{}, do: state

  defp wrote(state, i, %{} = ctx) do
    for dataset <- written(i, ctx), reduce: state, do: (state -> wrote(state, dataset, i))
  end

  defp wrote(state, dataset, i),
    do: update_in(state.wrote[dataset], &MapSet.put(&1 || @none, i))

  defp without(nil, _calls, _ctx), do: nil

  defp without(state, calls, ctx) do
    for call <- calls, dataset <- written(call, ctx), reduce: state do
      state -> update_in(state.wrote[dataset], &MapSet.delete(&1 || @none, call))
    end
  end

  # By the edge, the calls that did not write there, as their result is null, and their
  # code does not return null. If one of several may run after another, only the last
  # gave the result.
  defp empty(ctx) do
    for {i, edges} <- ctx.plan.ways,
        %{"when" => %{"tests" => value, "in" => [%{"constant" => "null"}]}} = edge <- edges,
        calls = for(%{"node" => call} <- value["one_of"] || [value], do: call),
        wrote = Enum.filter(calls, &(not called(&1, ctx).nothing? and written(&1, ctx) != [])),
        wrote != [],
        later = Enum.flat_map(calls, &Map.get(ctx.plan.then, &1, [])),
        later = Origins.leading(later, ctx.plan.then, %{i => true}),
        not Enum.any?(calls, &is_map_key(later, &1)),
        into: %{},
        do: {edge, wrote}
  end

  defp written(i, ctx) do
    own = for a <- Map.get(ctx.at, i, []), does <- a.does, do: {a.dataset, does.kinds}

    for {dataset, kinds} <- Enum.concat(own, called(i, ctx).accesses),
        kinds != ["read"],
        uniq: true,
        do: dataset
  end

  defp called(i, ctx) do
    case ctx.plan.calls[i] do
      {_, step} -> loose(step, ctx)
      nil -> %Loose{}
    end
  end

  defp kept_of(state) do
    for({{dataset, _} = access, _} <- state.accesses, do: {access, dataset, nil}) ++
      for {{_, dataset} = of, saved} <- state.later,
          do: {{of, saved.access.kinds}, dataset, saved}
  end

  # The first place counts, but one where it stays before others.
  defp kept(walk, more) do
    first = fn _, new, old -> if elem(new, 1) and not elem(old, 1), do: new, else: old end
    %{walk | kept: Map.merge(more, walk.kept, first)}
  end

  # What a called function wrote before an exception, of the objects of the caller.
  defp kept_here(kept, into, model) do
    before = %{into.before | accesses: %{}, later: %{}}
    # What it deleted before, to save the object of it may create again.
    deleted = for {{of, ["delete"]}, _} <- kept, into: %{}, do: {dataset(of), true}

    for {{of, kinds} = key, {place, stays?, saved}} <- kept, reduce: %{} do
      here ->
        found =
          with true <- saved != nil,
               false <- is_map_key(deleted, dataset(of)) and {:halt, nil},
               {:cont, state} <- later({of, saved}, before, into, model) do
            kept_of(state)
          else
            false -> [{key, of, nil}]
            {:halt, nil} -> [{{elem(of, 1), kinds}, elem(of, 1), nil}]
          end

        for {key, _dataset, saved} <- found, into: here, do: {key, {place, stays?, saved}}
    end
  end

  defp act(%{"kind" => "read"} = node, _i, state, walk, ctx) do
    case Value.field(node, walk.values, ctx.plan.class, ctx.model) do
      {:field, object, field, _} when object != nil ->
        {state, now(state, object, field, ctx), walk}

      value ->
        {state, value, walk}
    end
  end

  defp act(%{"kind" => "write"} = node, i, state, walk, ctx) do
    case Value.field(node, walk.values, ctx.plan.class, ctx.model) do
      {:field, object, field, _} ->
        set = node["value"] |> read(state, walk, ctx) |> Value.stored(field, ctx.model)
        {set(state, object, field, set, i, place(node, ctx), ctx), :unknown, walk}

      _ ->
        {state, :unknown, walk}
    end
  end

  defp act(%{"kind" => kind} = node, i, state, walk, ctx) when kind in ["call", "create"] do
    on = if kind == "create", do: {:obj, {:new, i}}, else: read(node["on"], state, walk, ctx)
    given = given(node, walk, ctx)

    walk = saves(walk, ctx.plan.calls[i], i, state, given, node, ctx)
    {state, value, walk} = call(ctx.plan.calls[i], node, i, state, on, given, walk, ctx)

    cond do
      kind == "create" -> {state, on, walk}
      state == nil -> {nil, :unknown, walk}
      node["same_as"] -> {state, read(node["same_as"], state, walk, ctx), walk}
      node["by_way"] -> {state, given_back(node, nil, state, walk, ctx), walk}
      value == :unknown -> {state, Value.named(node, on, ctx.model), walk}
      true -> {state, value, walk}
    end
  end

  defp act(_node, _i, state, walk, _ctx), do: {state, :unknown, walk}

  defp given(node, walk, ctx), do: Value.arguments(node, walk.values, ctx.plan.class, ctx.model)

  # What a `return` or a call gives, by what the code asked for, if the map tells that.
  defp given_back(%{"by_way" => ways}, value, state, walk, ctx) do
    case Answer.by_way(ways, &read(&1, state, walk, ctx), ctx.model) do
      :unknown -> read(value, state, walk, ctx)
      answer -> answer
    end
  end

  defp given_back(_node, value, state, walk, ctx), do: read(value, state, walk, ctx)

  defp accesses(nil, value, _i, _node, walk, _ctx), do: {nil, value, walk}

  defp accesses(state, value, i, node, walk, ctx) do
    {state, value} =
      for access <- Map.get(ctx.at, i, []), reduce: {state, value} do
        {nil, value} ->
          {nil, value}

        {state, value} ->
          read = &read(&1, state, walk, ctx)

          {now, returned} =
            Saving.access(state, access, read, i, {"object", place(node, ctx)}, ctx.model)

          {now, if(returned == :unknown, do: value, else: returned)}
      end

    {state, value, walk}
  end

  defp place(node, ctx), do: {ctx.plan.method, node["line"]}

  defp read(value, state, walk, ctx) do
    case Value.read(value, walk.values, ctx.plan.class, ctx.model) do
      # It is read here, but where the code did it is not known.
      {:field, object, field, 0} = found ->
        if match?({_, 0, _}, State.field(state, object, field, ctx.model)),
          do: found,
          else: :unknown

      found ->
        found
    end
  end

  defp now(state, object, field, ctx),
    do: {:field, object, field, elem(State.field(state, object, field, ctx.model), 1)}

  # It may be any of the objects that are known.
  defp set(state, nil, field, set, tag, place, ctx) do
    state
    |> State.stray(%{field => {set, tag, place}}, fn _object, _field -> false end, ctx.model)
    |> State.put_loose(field, {[], set}, {"object", place})
  end

  defp set(state, object, field, set, tag, place, ctx) do
    {table, _, _} = State.field(state, object, field, ctx.model)
    # Of several objects of a record, the map does not tell which this is.
    now = if object in state.doubled, do: Table.add(table, set), else: Table.put(table, set)
    State.put_field(state, object, field, {now, tag, place})
  end

  # ---- Tests ----

  # The state where a test passes, or nil if it cannot.
  defp asked(state, nil, _walk, _ctx), do: state

  defp asked(state, test, walk, ctx) do
    value = Value.read(test["tests"], walk.values, ctx.plan.class, ctx.model)
    asked = Answer.asked(test, &Value.read(&1, walk.values, ctx.plan.class, ctx.model))
    if asked, do: test(state, value, asked, ctx.model), else: state
  end

  defp test(state, {:field, object, field, tag}, test, model) when object != nil do
    test = Value.asked(test, field, model)

    case State.field(state, object, field, model) do
      {table, ^tag, place} when test != nil ->
        # Several objects of a record may hold different values of these.
        if object in state.doubled and not Table.single?(table) do
          state
        else
          state
          |> State.put_field(object, field, {Table.keep(table, test), tag, place})
          |> possible(object, field, model)
        end

      _ ->
        state
    end
  end

  defp test(state, :cut, _test, _model), do: %{state | cut: true}
  defp test(state, {:param, i}, test, _model), do: argument(state, i, test)

  defp test(state, {:answer, entries}, test, model) do
    ways = Answer.ways(entries, test)

    if [] in ways,
      do: state,
      else:
        for(asked <- ways, now = all(asked, state, model), do: now) |> State.join(:answer, model)
  end

  defp test(state, value, {how, constants} = test, model) do
    case value do
      {:obj, _} when constants == [@null] ->
        if how == :not_in, do: state

      {:obj, :this} ->
        argument(state, :this, test)

      {:found, row, there} when constants == [@null] ->
        State.there(state, row, there, how == :not_in, model)

      _ ->
        if Answer.holds?(value, test) != false, do: state
    end
  end

  defp argument(state, i, test) do
    table = Table.keep(State.argument(state, i), test)
    if Table.from?(table, :present), do: %{state | arguments: Map.put(state.arguments, i, table)}
  end

  defp all(asked, state, model) do
    Enum.reduce_while(asked, state, fn {value, test}, state ->
      case test(state, value, test, model) do
        nil -> {:halt, nil}
        state -> {:cont, state}
      end
    end)
  end

  defp possible(state, {:row, _, _} = row, _field, model), do: State.agree(state, row, model)

  defp possible(state, object, field, model) do
    {table, _, _} = State.field(state, object, field, model)
    if Table.from?(table, :present), do: state
  end

  # ---- Calls ----

  defp call(nil, node, _i, state, on, given, walk, ctx),
    do: {outside(node, state, on, given, ctx), :unknown, walk}

  defp call({:one, callee}, node, i, state, on, given, walk, ctx) do
    made? = node["kind"] == "create" and node["class"] in ctx.model.holding
    state = if made?, do: known(state, {:new, i}, node["class"]), else: state

    case ctx.known[callee] do
      %{state: _} = result ->
        put_in_place(result, node, i, state, on, given, walk, ctx)

      {:open, why} ->
        loosely(loose(callee, ctx), why, node, i, state, given, walk, ctx)
    end
  end

  defp call({why, step}, node, i, state, _on, given, walk, ctx) do
    loose = ctx.loose |> Map.get(step, %Loose{}) |> Loose.forget(ctx.model)
    loosely(loose, {why, place(node, ctx)}, node, i, state, given, walk, ctx)
  end

  # What a called function without code that creates or updates the record of an
  # object does with the one that it gets here.
  defp saves(walk, {:one, callee}, i, state, given, node, ctx) do
    callee = Plan.function(callee)

    accesses =
      if Model.code?(ctx.model.by_id[callee]),
        do: [],
        else: Map.get(ctx.model.accesses, callee, [])

    value = &if(match?(%{"parameter" => _}, &1), do: given.(&1["parameter"]), else: :unknown)
    either? = &(&1.object && ["create", "update"] -- &1.kinds == [])
    state = %{state | accesses: %{}}
    why = {"object", place(node, ctx)}

    for access <- accesses,
        does = Enum.filter(access.does, either?),
        does != [],
        access = %{access | does: does},
        {%{accesses: made}, _} <- [Saving.access(state, access, value, i, why, ctx.model)],
        {_dataset, kinds} <- Map.keys(made),
        reduce: walk do
      walk ->
        kind = if match?([_], kinds), do: hd(kinds), else: :either
        same = &if(&1 == kind, do: kind, else: :either)
        %{walk | saves: Map.update(walk.saves, callee, kind, same)}
    end
  end

  defp saves(walk, _call, _i, _state, _given, _node, _ctx), do: walk

  defp loose(callee, ctx), do: Map.get(ctx.loose, Plan.function(callee), %Loose{})

  defp known(state, object, class),
    do: %{state | memory: Map.put(state.memory, {object, :known}, class)}

  # A class whose constructor the map does not have may set any fields.
  defp outside(node, state, on, given, ctx) do
    if node["kind"] == "create" or node["constructor"] == true or
         node["standard_library"] == true,
       do: state,
       else:
         handed(
           state,
           [on | Enum.map(0..(length(node["from"] || []) - 1)//1, given)],
           place(node, ctx)
         )
  end

  # Code outside the map may change the objects that it gets.
  defp handed(state, values, place) do
    held? =
      Enum.any?(values, fn value ->
        object = Value.object(value)

        object != nil and
          (match?({:row, _, _}, object) or
             Enum.any?(Map.keys(state.memory), &(elem(&1, 0) == object and elem(&1, 1) != :known)))
      end)

    if held?, do: %{state | open: state.open || {"outside", place}}, else: state
  end

  defp loosely(loose, why, node, i, state, given, walk, ctx) do
    # What it stores of an object holds what the object does here.
    saved =
      for {dataset, i} <- loose.given, object = Value.object(given.(i)), do: {dataset, object}

    held = held(state, saved, ctx.model)

    loose =
      loose
      |> Loose.resolve(given, ctx.model)
      |> Loose.union(%Loose{fields: held})

    walk = if loose.rejects?, do: reject(walk, state, place(node, ctx)), else: walk
    {loosely(state, loose, why, i, ctx.model), :unknown, walk}
  end

  @doc "The state after code that does all this in any order, or not."
  @spec loosely(State.t(), Loose.t(), State.why(), term(), Model.t()) :: State.t()
  def loosely(state, loose, why, tag, model) do
    sets = for {field, {_, [_ | _] = set}} <- loose.fields, into: %{}, do: {field, set}

    datasets =
      for {dataset, kinds} <- loose.accesses, kinds != ["read"], reduce: %{} do
        acc ->
          ends =
            if(kinds == ["delete"], do: [], else: [:unknown]) ++
              if kinds == [] or "delete" in kinds, do: [:absent], else: []

          Map.update(acc, dataset, ends, &(ends ++ &1))
      end

    state = State.disturb(state, {:loose, tag}, why, sets, datasets, model)
    state = if loose.more?, do: %{state | open: state.open || {"size", elem(why, 1)}}, else: state

    state =
      Enum.reduce(loose.accesses, state, fn key, state ->
        State.put_access(state, key, {:possible, why})
      end)

    Enum.reduce(loose.fields, state, fn {field, found}, state ->
      State.put_loose(state, field, found, why)
    end)
  end

  # ---- What a called function does, at the place of the call ----

  defp put_in_place(result, node, i, before, on, given, walk, ctx) do
    place = place(node, ctx)

    walk =
      cond do
        result.state == nil and result.failed == nil -> reject(walk, before, place)
        result.rejects? -> rejected(walk, before, place)
        true -> walk
      end

    into = %{
      on: on,
      given: given,
      tag: i,
      place: place,
      rows: rows(result.state, given, i),
      before: before
    }

    walk = kept(walk, kept_here(result.kept, into, ctx.model))

    failed =
      with %State{} = after_ <- result.failed,
           into = %{into | rows: rows(after_, given, i)},
           %State{} = state <- combined(before, after_, into, ctx.model),
           do: %{state | failed: after_.failed}

    walk = failing(walk, i, failed, ctx)

    cond do
      result.state == nil ->
        {nil, :unknown, walk}

      into.rows |> Map.values() |> Enum.uniq() |> length() < map_size(into.rows) ->
        # Two of its records are one here.
        loose = loose(elem(ctx.plan.calls[i], 1), ctx)
        loosely(loose, {"object", place}, node, i, before, given, walk, ctx)

      true ->
        state = combined(before, result.state, into, ctx.model)
        {state, state && value(result, state, into, ctx.model), walk}
    end
  end

  # The records of the called function, as the caller knows them.
  defp rows(nil, _given, _tag), do: %{}

  defp rows(state, given, tag) do
    rows = for({row, nil} <- Map.keys(state.data), do: row) |> Enum.sort()

    for {{:row, dataset, key} = row, n} <- Enum.with_index(rows),
        into: %{},
        do: {row, {:row, dataset, key(key, given, {tag, n})}}
  end

  defp key({kind, _}, _given, tag) when kind in [:fresh, :at], do: {kind, tag}
  defp key({:constant, _} = constant, _given, _tag), do: constant

  defp key({:param, i}, given, tag) do
    case given.(i) do
      {kind, _} = known when kind in [:param, :constant] -> known
      _ -> {:at, tag}
    end
  end

  defp object(:this, into), do: Value.object(into.on)
  defp object({:param, i}, into), do: Value.object(into.given.(i))
  defp object({:row, _, _} = row, into), do: into.rows[row]
  defp object({:new, node}, into), do: {:new, {into.tag, node}}

  defp combined(before, after_, into, model) do
    stirred = State.stir(before, stirred(after_, into, model), Map.values(into.rows), model)

    with %State{} = state <- arguments(stirred, after_, into, model),
         state = objects(state, after_, into, model),
         state = fields(state, before, after_, into, model),
         state = strayed(state, after_, into, model),
         state = records(state, before, after_, into, model),
         %State{} = state <-
           Enum.reduce_while(Map.values(into.rows), state, &agree(&1, &2, model)),
         %State{} = state <-
           Enum.reduce_while(Enum.sort(after_.later), state, &later(&1, &2, into, model)) do
      # That may have been stored after what is saved only here.
      any = if after_.later == %{}, do: %{}, else: any(after_, into, model)
      state = State.stored_any(state, any, model)
      accesses = Enum.sort(after_.accesses)

      state =
        Enum.reduce(accesses, state, fn {key, sure}, s -> State.put_access(s, key, sure) end)

      state =
        Enum.reduce(after_.loose, state, fn {f, {a, s, why}}, acc ->
          State.put_loose(acc, f, {a, filled(s, f, into, model)}, why)
        end)

      %{
        state
        | open: state.open || located(after_.open, into),
          unstored:
            Map.new(after_.unstored, fn {dataset, why} -> {dataset, located(why, into)} end)
            |> Map.merge(state.unstored),
          limits: state.limits || after_.limits
      }
    end
  end

  defp stirred(after_, into, model) do
    Map.new(after_.stirred, fn {dataset, columns} ->
      {dataset,
       Map.new(columns, fn {column, values} ->
         {column, filled(values, model.stored_in[{dataset, column}], into, model)}
       end)}
    end)
  end

  # The objects that the caller holds stay as they are, but what the called
  # function reads again may be the same object, or a new one.
  defp objects(state, after_, into, model) do
    for {row, here} <- Enum.sort(into.rows), here in state.loaded, reduce: state do
      state ->
        state = State.hold(state, here, model)

        if row in after_.loaded,
          do: state |> State.load(here, {:call, into.tag, 0}, model) |> elem(0),
          else: state
    end
  end

  defp located({reason, {_, nil}}, into), do: {reason, into.place}
  defp located(why, _into), do: why

  defp agree(row, state, model) do
    case State.agree(state, row, model) do
      nil -> {:halt, nil}
      state -> {:cont, state}
    end
  end

  defp arguments(state, after_, into, model) do
    asked =
      for {i, table} <- Enum.sort(after_.arguments),
          do: {if(i == :this, do: into.on, else: into.given.(i)), Table.passes(table)}

    all(asked, state, model)
  end

  defp filled(values, field, into, model) do
    values
    |> Enum.flat_map(fn
      {:param, i} ->
        Value.stored(into.given.(i), field, model)

      {:held, i} ->
        object = Value.object(into.given.(i))
        if object, do: values(into.before, object, field, model), else: [:unknown]

      value ->
        [value]
    end)
    |> :ordsets.from_list()
  end

  defp filled_table(table, field, into, model),
    do: Table.map(table, &filled(&1, field, into, model))

  defp fields(state, before, after_, into, model) do
    for {{object, field}, found} <- Enum.sort(after_.memory), reduce: state do
      state ->
        case {object(object, into), field} do
          {nil, :known} -> state
          {object, :known} -> known(state, object, found)
          {nil, field} -> unheld(state, field, found, into, model)
          {here, field} -> held(state, before, {object, here}, field, found, into, model)
        end
    end
  end

  # What is set on an object that the caller does not know.
  defp unheld(state, _field, {_, _, nil}, _into, _model), do: state

  defp unheld(state, field, {table, _, _}, into, model),
    do:
      State.put_loose(state, field, {[], set(table, field, into, model)}, {"object", into.place})

  defp set(table, field, into, model),
    do: table |> Table.values() |> filled(field, into, model)

  # What the called function may have set on any object. What it tells of the
  # objects that it got has that already, but for what it set on one that only
  # it knows. Those that it has made itself, only it may have changed.
  defp strayed(state, after_, into, model) do
    seen =
      for {{object, field}, _} <- after_.memory,
          into: MapSet.new(),
          do: {object(object, into), field}

    made? = &match?({:new, {tag, _}} when tag == into.tag, &1)

    unheld =
      for {{object, {_, _} = field}, {table, _, place}} when place != nil <- after_.memory,
          object(object, into) == nil,
          do: {field, set(table, field, into, model)}

    state
    |> State.stray(any(after_, into, model), &({&1, &2} in seen or made?.(&1)), model)
    |> State.stray(sets(unheld, into), fn object, _field -> made?.(object) end, model)
  end

  defp any(after_, into, model) do
    sets(
      for({f, {values, _, _}} <- after_.strayed, do: {f, filled(values, f, into, model)}),
      into
    )
  end

  defp sets(found, into) do
    for {field, sets} <- Enum.group_by(found, &elem(&1, 0), &elem(&1, 1)), into: %{} do
      set = sets |> Enum.concat() |> :ordsets.from_list()
      {field, {set, {:call, into.tag, :strayed}, into.place}}
    end
  end

  defp held(state, before, {object, here}, field, {table, tag, place}, into, model) do
    table = filled_table(table, field, into, model)
    tag = &if(tag == 0, do: &1, else: {:call, into.tag, tag})

    found =
      case object do
        {:new, _} ->
          {table, tag.(0), place && into.place}

        {:row, _, _} ->
          {now, known?} = loaded(before, here, field, table, model)
          {now, if(known?, do: {:call, into.tag, 0}, else: tag.(0)), place}

        _ ->
          {held, last, set} = State.field(state, here, field, model)
          now = Table.compose(held, table)
          now = if here in state.doubled, do: Table.union(held, now), else: now
          {now, tag.(last), if(place, do: into.place, else: set)}
      end

    State.put_field(state, here, field, found)
  end

  # What the object of a record holds that the function loads, and whether
  # the caller may hold an object of this record already.
  defp loaded(before, {:row, dataset, _} = row, field, table, model) do
    now = Table.compose(State.data(before, row, model.columns[{dataset, field}]), table)

    if row in before.loaded do
      {held, _, _} = State.field(before, row, field, model)
      {Table.union(held, now), true}
    else
      {now, false}
    end
  end

  defp records(state, before, after_, into, model) do
    state =
      for {{{:row, dataset, _} = row, column}, table} <- after_.data, reduce: state do
        state ->
          here = into.rows[row]

          table =
            if column,
              do: filled_table(table, model.stored_in[{dataset, column}], into, model),
              else: table

          State.put_data(
            state,
            here,
            column,
            Table.compose(State.data(before, here, column), table)
          )
      end

    loaded = for row <- after_.loaded, into: state.loaded, do: into.rows[row]

    saved =
      for {object, row} <- after_.records,
          here = object(object, into),
          into: state.records,
          do: {here, into.rows[row]}

    %{state | loaded: loaded, records: saved}
  end

  # What the called function saves of an object that it got.
  defp later({{object, _}, saved}, state, into, model) do
    here = object(object, into)
    save = saved.access
    why = {"object", into.place}
    tag = {into.tag, :later}

    now =
      if here == nil do
        Saving.unknown(state, save.dataset, save.kinds, tag, why, model)
      else
        # The object as it was when it was saved, then as it is at the end.
        fields = for {^here, {_, _} = field} <- Map.keys(state.memory), do: field
        fields = Enum.uniq(fields ++ Map.keys(saved.fields))
        ended = Map.new(fields, &{{here, &1}, State.field(state, here, &1, model)})

        with %State{} = then_ <- as_saved(state, here, saved.fields, fields, tag, into, model),
             %State{} = done <- Saving.save(then_, here, save, tag, why, model) do
          %{done | memory: Map.merge(done.memory, ended, &saved/3)}
        end
      end

    now = if saved.sure?, do: now, else: State.join(Enum.filter([state, now], & &1), tag, model)
    if now, do: {:cont, now}, else: {:halt, nil}
  end

  # What was saved and has not changed since is not left to save.
  defp saved(_key, {table, _, nil}, {table, tag, _}), do: {table, tag, nil}
  defp saved(_key, _saved, now), do: now

  # The state where an object holds what the called function saved of it, or
  # `nil` if it cannot get there.
  defp as_saved(state, here, saved, fields, tag, into, model) do
    Enum.reduce_while(fields, state, fn field, state ->
      table = saved |> Map.get(field, Table.field()) |> filled_table(field, into, model)
      {held, _, _} = State.field(into.before, here, field, model)
      now = Table.compose(held, table)

      if Table.values(now) == [],
        do: {:halt, nil},
        else: {:cont, State.put_field(state, here, field, {now, tag, into.place})}
    end)
  end

  defp value(%{value: {:param, i}}, _state, into, _model), do: into.given.(i)

  defp value(%{value: {:answer, entries}} = result, state, into, model),
    do: Answer.new(entries, &value(%{result | value: &1}, state, into, model))

  defp value(%{value: {:obj, object}}, _state, into, _model),
    do: if(here = object(object, into), do: {:obj, here}, else: constant(object, into))

  defp value(%{value: {:found, row, there}} = result, state, into, _model) do
    # A function with too much to tell apart no longer knows its records.
    if here = into.rows[row] do
      same? = State.data(result.state, row, nil) == there
      {:found, here, if(same?, do: State.data(state, here, nil), else: :before)}
    else
      :unknown
    end
  end

  defp value(%{value: {:field, object, field, tag}} = result, state, into, model) do
    here = object(object, into)

    if here != nil and elem(State.field(result.state, object, field, model), 1) == tag,
      do: {:field, here, field, elem(State.field(state, here, field, model), 1)},
      else: :unknown
  end

  defp value(%{value: value}, _state, _into, _model), do: value

  # A constant that the function runs on is no object with fields.
  defp constant(:this, into), do: into.on
  defp constant(_object, _into), do: :unknown
end
