# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapLifecycle do
  @moduledoc """
  What the entries of a map do to its stored data: which of them create,
  read, update or delete the records of a dataset, from which value to which
  they take a field, and which values they need before.

  It reads only what the specification says about code (`control_flow` with
  `when`, `of`, `same_as` and `throws_if`), accesses (`operations`) and
  stored fields (`maps`), and knows no technology or language. The core runs
  it once for a map, when all links are known; every reader finds the
  results in the map: `usage` of a dataset, `runs_after` of the link of an
  entry, and `saves` of a call.

  Each function is evaluated once, after those that it calls
  (`SdmapReach.CalleesFirst`), so the work grows with the code and
  the calls. Where an entry calls less than others do (`calls` of its link),
  the functions that lead there are evaluated again for it. Up to 32 values
  of a field and 32 fields of a function are told apart; past that, the
  results say less of the values, and why, but not of the accesses.
  """

  alias SdmapLifecycle.{Code, Loose, Model, Plan, State, Table}
  alias SdmapReach.{CalleesFirst, CallTargets, Concurrent, Given, Origins}
  alias SdmapSdk.{Element, Link, Parallel}

  @entries ~w(exposes listens handles offers)

  # Another process gets at least so many functions at once, if there are.
  @few 16

  @typedoc "What functions do for any entry (`evaluated/5`)."
  @opaque evaluated ::
            {entries :: MapSet.t(), results :: tuple(), Model.t(),
             given :: %{String.t() => [String.t()]}}
            | nil

  @doc """
  What each function does that entries lead to, for `usage/3`. `targets` is what
  the calls of the whole map run. What the links of entries say of the methods
  behind them (`SdmapReach.Entries`) does not count yet. With `shared?`, most of
  what is given lies where every process reads it without a copy of its own, and
  functions are evaluated in several processes; the result is the same.
  """
  @spec evaluated(
          [Element.t()],
          [Link.t()],
          CallTargets.t(),
          %{String.t() => Element.t()},
          boolean()
        ) :: evaluated()
  def evaluated(elements, links, targets, by_id, shared? \\ false) do
    entries =
      if Enum.any?(links, &(&1.type in ["reads", "writes"])), do: entries(links, by_id), else: []

    from = entries |> Enum.map(& &1.from) |> Enum.concat(saving(links, by_id)) |> Enum.uniq()

    if from != [] do
      # What methods do for the constants of a call counts for that call alone.
      {targets, elements, links, of} = CallTargets.apart(targets, elements, links)
      by_id = if of == %{}, do: by_id, else: Map.new(elements, &{&1.id, &1})

      model =
        elements
        |> Model.new(links, targets, by_id, shared?)
        |> Model.answering(Enum.map(entries, & &1.from))
        |> Map.put(:methods, of)

      given = of |> Enum.sort() |> Enum.group_by(&elem(&1, 1), &elem(&1, 0))
      {MapSet.new(entries, &Link.sort_key/1), base(from, model, shared?), model, given}
    end
  end

  @doc "The elements and links with what entries do to stored data."
  @spec usage([Element.t()], [Link.t()], evaluated(), boolean()) :: {[Element.t()], [Link.t()]}
  def usage(elements, links, evaluated, shared? \\ false)
  def usage(elements, links, nil, _shared?), do: {elements, links}

  def usage(elements, links, {entries, base, model, given}, shared?) do
    found =
      for(%{type: type} = l when type in @entries <- links, Link.sort_key(l) in entries, do: l)
      |> Enum.group_by(&(&1 |> Given.naming(given) |> called()))
      |> served(base, model, shared?)

    done = for {done, _cut} <- found, one <- done, into: %{}, do: {Link.sort_key(one.link), one}

    # The datasets and fields that the bounds of `Loose` left out somewhere.
    cut = Enum.reduce(found, elem(base, 3), fn {_done, cut}, all -> MapSet.union(all, cut) end)

    {with_usage(elements, done, cut, model, shared?),
     links |> with_needs(done) |> with_saves(elem(base, 2))}
  end

  # What each function does for any entry.
  defp base(from, model, true),
    do: Parallel.with_workers(model, &evaluate(from, model.steps, model, nothing(), &1))

  defp base(from, model, false), do: evaluate(from, model.steps, model, nothing(), nil)

  defp nothing, do: {%{}, %{}, %{}, MapSet.new()}

  # The code that calls functions without code that create or update a record.
  defp saving(links, by_id) do
    either =
      for %{type: "writes", attributes: %{"operations" => operations}} = l <- links,
          ["create", "update"] -- for(o <- operations, o["object"], do: o["operation"]) == [],
          not Model.code?(by_id[l.from]),
          into: MapSet.new(),
          do: l.from

    for %{type: "calls", from: from, to: to} <- links, to in either, uniq: true, do: from
  end

  # The links of the entries that the map shows (`SdmapSpec.Contract.exposed/2`).
  defp entries(links, by_id) do
    entries =
      for %{type: type} = l when type in @entries <- links,
          match?(%{attributes: %{"contract" => _}}, by_id[l.to]),
          match?(%{type: "function"}, by_id[l.from]),
          do: l

    entries
    |> SdmapSpec.Contract.exposed(&by_id[&1.to].attributes["contract"]["technology"])
    |> Enum.sort_by(&Link.sort_key/1)
  end

  # What the entries do, by the function of each and what its link names of the methods
  # behind it (`SdmapReach.Entries`), each with what the bounds left out. Only functions
  # that lead to such a method can do something else there, the others are as in `base`.
  defp served(entries, base, model, shared?) do
    named = for {{_from, %{} = named}, _} <- entries, id <- Model.named(named), uniq: true, do: id
    callers = for {id, steps} <- model.steps, to <- steps, do: {to, id}
    leading = Origins.leading(named, Enum.group_by(callers, &elem(&1, 0), &elem(&1, 1)))
    ways = for {id, steps} <- model.steps, is_map_key(leading, id), do: {id, steps}

    data = %{
      base: base,
      model: model,
      leading: leading,
      dispatched: Model.dispatched(model, named),
      ways: ways(ways, leading)
    }

    if shared?,
      do: Parallel.map(Enum.to_list(entries), data, &serve/2),
      else: Enum.map(entries, &serve(&1, data))
  end

  defp serve({{from, named}, links}, %{base: base, model: model} = data) do
    narrowed = if named, do: Model.narrowed(model, data.dispatched, named), else: %{}

    {results, loose, _saves, cut} =
      if narrowed == %{} do
        base
      else
        own = ways(narrowed, Map.merge(data.leading, narrowed))
        ways = Map.merge(data.ways, own)
        evaluate([from], ways, Model.for_entry(model, narrowed, named), base, nil)
      end

    {for(link <- links, do: entry(link, results[from], loose[from], model)), cut}
  end

  defp ways(steps, leading),
    do: Map.new(steps, fn {id, to} -> {id, Enum.filter(to, &is_map_key(leading, &1))} end)

  defp called(%Link{from: from} = link), do: {from, SdmapReach.named(link)}

  # What each function does that the entries lead to along `ways`. Those of one
  # wave do not depend on each other. `map` maps in processes that hold the
  # model (`SdmapSdk.Parallel.with_workers/2`), or is nil.
  defp evaluate(from, ways, model, known, map) do
    Enum.reduce(CalleesFirst.waves(from, ways), known, fn wave, known ->
      wave |> functions(known, model, map) |> Enum.reduce(known, &with_function/2)
    end)
  end

  defp with_function({results, loose, saves, cut}, {all_results, all_loose, all_saves, all_cut}) do
    {Map.merge(all_results, results), Map.merge(all_loose, loose), Map.merge(all_saves, saves),
     MapSet.union(all_cut, cut)}
  end

  # Calls of which `function/3` only puts together what is known stay here: handing
  # that to another process takes longer. The others get what is known of
  # the functions that they call, once for each chunk.
  defp functions(wave, known, model, map) do
    {code, calls} =
      Enum.split_with(wave, fn {group, _} -> map != nil and Enum.any?(group, &is_binary/1) end)

    done = for group <- calls, do: function(group, known, model)

    code
    |> Enum.chunk_every(max(div(length(code), 16), @few))
    |> Enum.map(&{&1, known_to(&1, known, model)})
    |> run(map)
    |> Enum.concat(done)
  end

  defp run([], _map), do: []

  defp run(chunks, map) do
    chunks
    |> map.(fn {groups, known}, model ->
      for group <- groups, do: function(group, known, model)
    end)
    |> Enum.concat()
  end

  # The steps of a function are functions, or calls whose own steps are.
  defp known_to(groups, {results, loose, _saves, _cut}, model) do
    of = &Map.get(model.steps, &1, [])
    steps = for {group, _} <- groups, id <- group, step <- [id | of.(id)], do: step
    steps = Enum.uniq(steps)
    steps = Enum.uniq(steps ++ for(id <- steps, not is_binary(id), to <- of.(id), do: to))
    asked = for id <- steps, id <- [id, {:reading, id}], do: id
    {Map.take(results, asked), Map.take(loose, steps), %{}, nil}
  end

  # Functions that lead back to themselves do all that any of them does, so for an
  # entry they do what they do for any: that is known of one of them then.
  defp function({group, circle?}, {_results, loose, _saves, _cut} = known, model) do
    case circle? && Enum.find_value(group, &loose[&1]) do
      %Loose{} = all -> {%{}, Map.new(group, &{&1, all}), %{}, MapSet.new()}
      _ -> evaluated({group, circle?}, known, model)
    end
  end

  defp evaluated({group, circle?}, {results, loose, _saves, _cut}, model) do
    functions = for id <- group, is_binary(id), function = model.by_id[id], do: function
    plans = Map.new(functions, &{&1.id, Plan.new(&1, model)})

    returned = &Code.returned(results[&1])
    own = for id <- group, do: loosely(id, plans[id], loose, returned, model)
    %{cut: cut} = all = Enum.reduce(own, %Loose{}, &Loose.union/2)
    all = %{all | cut: MapSet.new()}
    all = if circle?, do: Loose.forget(all, model), else: all
    mine = Map.new(group, &{&1, all})
    loose = Map.merge(loose, mine)

    found =
      for {id, plan} <- plans,
          {key, model} <- [{id, model}, {{:reading, id}, Model.reading(model, id)}],
          model != nil,
          into: %{},
          do: {key, run(plan, circle?, results, loose, model)}

    saves = for {id, {_, %{} = own}} when own != %{} <- found, into: %{}, do: {id, own}
    {Map.new(found, fn {id, {result, _}} -> {id, result} end), mine, saves, cut}
  end

  defp run(plan, true, _results, _loose, _model),
    do: {{:open, {"recursion", {plan.id, line(plan)}}}, %{}}

  defp run(plan, false, results, loose, model), do: Code.run(plan, results, loose, model)

  # A step that is no function stands for all that it leads to.
  defp loosely(step, nil, loose, _returned, model) do
    for id <- Map.get(model.steps, step, []), known = loose[id], reduce: %Loose{} do
      all -> Loose.union(all, Loose.forget(known, model))
    end
  end

  defp loosely(_id, plan, loose, returned, model), do: Loose.of(plan, loose, returned, model)

  defp line(plan), do: Enum.find_value(plan.nodes, fn {_, node} -> node["line"] end)

  # ---- One entry ----

  # What an entry does, by dataset: its accesses, and by field how it changes
  # the values, which it needs, and what is not known more closely.
  defp entry(link, result, loose, model) do
    {state, failed, kept} =
      case result do
        %{answers: {state, failed}, kept: kept} ->
          {state && finished(state, model), failed && finished(failed, model), kept}

        {:open, why} ->
          {Code.loosely(%State{}, Loose.forget(loose, model), why, :entry, model), nil, %{}}
      end

    # What a listener writes before its sender goes on may be in a transaction of the sender.
    own? = not Concurrent.at_once?(link)

    %{
      link: link,
      accesses: accesses(state, kept, own?) ++ failed_accesses(failed, own?),
      fields:
        (fields(state, model) ++ failed_fields(failed, model)) |> maybe_lost(loose || %Loose{}),
      needs: needs(state, model)
    }
  end

  # A record may be deleted, by a cascade, where code touches what it consists of.
  defp maybe_lost(fields, %{touches: touches}) do
    touched = for {dataset, _} <- touches, do: dataset

    Enum.map(fields, fn
      {dataset, column, {:change, from, to, :sure}} = found ->
        if dataset in touched,
          do: {dataset, column, {:change, from, to, {:possible, nil}}},
          else: found

      found ->
        found
    end)
  end

  # The caller of an entry is not in the map, so any object that it hands
  # over is unknown.
  defp finished(state, model) do
    Enum.reduce(Enum.sort(state.later), state, fn {{object, _}, saved}, state ->
      %{dataset: dataset, kinds: kinds} = saved.access
      row = {:row, dataset, {:at, {:entry, object}}}
      sure = if saved.sure?, do: :sure, else: {:possible, nil}
      state = State.put_access(state, {dataset, kinds}, sure)
      ends = if kinds == ["delete"], do: [:absent], else: [:unknown]
      state = State.put_data(state, row, nil, %{else: ends, absent: ends})

      for field <- Map.get(model.followed, dataset, []),
          kinds != ["delete"],
          reduce: %{state | open: state.open || {"object", {nil, nil}}} do
        state ->
          values = saved.fields |> Map.get(field, %{else: [:unknown]}) |> Table.values()
          on = &Model.writes?(model, &1, dataset, field)

          State.put_data(state, row, model.columns[{dataset, field}], %{
            else: if(on.("update"), do: values, else: [:same]),
            absent: if(on.("create"), do: values, else: [:unknown])
          })
      end
    end)
  end

  defp stored({:possible, nil}, dataset, [_ | _] = kinds, state) when kinds != ["read"],
    do: {:possible, state.unstored[dataset]}

  defp stored(sure, _dataset, _kinds, _state), do: sure

  defp accesses(state, kept, own?) do
    returned = if state, do: state.accesses, else: %{}

    for(
      {{dataset, kinds}, sure} <- returned,
      do: {dataset, kinds, stored(sure, dataset, kinds, state)}
    ) ++
      for {{of, kinds}, {place, stays?, _saved}} <- kept,
          dataset = if(is_tuple(of), do: elem(of, 1), else: of),
          do: {dataset, kinds, {:kept, if(kinds != ["read"], do: place), stays? and own?}}
  end

  # What a way does that answers with an error: no exception undoes it.
  defp failed_accesses(nil, _own?), do: []

  defp failed_accesses(state, own?) do
    for {{dataset, kinds}, _} <- state.accesses,
        do:
          {dataset, kinds,
           {:kept, if(kinds != ["read"], do: state.failed),
            own? and not is_map_key(state.unstored, dataset)}}
  end

  defp failed_fields(state, model) do
    why = state && {:possible, {"rejected", state.failed}}

    for {dataset, column, found} <- fields(state, model), elem(found, 0) != :need do
      case found do
        {:change, from, to, :sure} -> {dataset, column, {:change, from, to, why}}
        _ -> {dataset, column, found}
      end
    end
  end

  # ---- The fields ----

  defp fields(nil, _model), do: []

  defp fields(state, model) do
    changes =
      for {{{:row, dataset, _}, column}, table} <- state.data,
          is_map_key(model.stored_in, {dataset, column}),
          change <- changes(table, state, state.unstored[dataset]),
          do: {dataset, column, change}

    needs =
      for {{{:row, dataset, _}, column}, table} <- state.data,
          is_map_key(model.stored_in, {dataset, column}),
          need = need(table),
          do: {dataset, column, need}

    unsaved =
      for {{{:row, dataset, _} = row, {_, _} = field}, {table, _, {_, _} = place}} <- state.memory,
          field in Map.get(model.followed, dataset, []),
          column = model.columns[{dataset, field}],
          # What it may only have got as any object is told as such below.
          {strayed, _, _} = state.strayed[field] || {[], nil, nil},
          set = unsaved(table, State.data(state, row, column)) -- strayed,
          set != [],
          do: {dataset, column, {:open, [], set, unsaved_why(state.loose[field], place)}}

    # An object of a dataset that the entry neither reads nor writes is none of it.
    loose =
      for dataset <- state.accesses |> Map.keys() |> Enum.map(&elem(&1, 0)) |> Enum.uniq(),
          field <- Map.get(model.followed, dataset, []),
          {asked, set, why} <- List.wrap(state.loose[field]),
          do: {dataset, model.columns[{dataset, field}], {:open, asked, set, why}}

    changes ++ needs ++ unsaved ++ loose
  end

  # An object that is saved, but the map does not tell which, may be this one.
  defp unsaved_why({_, set, why}, place),
    do: if(:unknown in set, do: why, else: {"unsaved", place})

  defp unsaved_why(nil, place), do: {"unsaved", place}

  # What the object of a record holds, but not the record.
  defp unsaved(table, stored) do
    for(
      {from, values} <- table,
      v <- values -- Table.at(stored, from),
      v not in [:same, :absent],
      do: v
    )
    |> Enum.uniq()
    |> Enum.sort()
  end

  defp changes(table, state, unstored) do
    # Which of several values the entry gets on from, another test may limit.
    from = for {from, [_ | _]} <- table, from != :absent, do: from
    limits = if match?([_, _ | _], from) or from == [:else], do: state.limits

    for {from, values} <- table,
        to <- values,
        to != :same and to != from,
        do:
          {:change, from(from, table), to,
           possible(values, state.open || (from != :absent && limits) || nil, unstored)}
  end

  defp from(:else, table), do: {:any, Table.constants(table)}
  defp from(from, _table), do: from

  defp possible([_], nil, _unstored), do: :sure
  defp possible(_values, open, unstored), do: {:possible, open || unstored}

  # The values that a record has to hold before, if not any will do.
  defp need(table) do
    constants = Table.constants(table)
    passing = Enum.reject(constants, &(Table.at(table, &1) == []))

    cond do
      Table.at(table, :absent) != [] -> nil
      Table.at(table, :else) == [] and passing != [] -> {:need, "in", passing}
      passing != constants -> {:need, "not_in", constants -- passing}
      true -> nil
    end
  end

  # What has to be there before the entry gets to its end.
  defp needs(nil, _model), do: []

  defp needs(state, model) do
    fields =
      for {dataset, column, {:need, how, values}} <- fields(state, model),
          values = same(values(values), model.same[{dataset, column}]),
          do: %{"dataset" => dataset, "field" => column, how => values}

    of = MapSet.new(fields, & &1["dataset"])

    records =
      for {{{:row, dataset, _}, nil}, table} <- state.data,
          Table.at(table, :absent) == [],
          dataset not in of,
          do: %{"dataset" => dataset}

    Enum.sort(Enum.uniq(fields ++ records))
  end

  # ---- The map ----

  defp with_needs(links, done) do
    Enum.map(links, fn link ->
      case link.type in @entries && done[Link.sort_key(link)] do
        %{needs: [_ | _] = needs} ->
          %{link | attributes: Map.put(link.attributes, "runs_after", needs)}

        _ ->
          link
      end
    end)
  end

  # Whether each call of a function that creates or updates a record does the one or the other.
  defp with_saves(links, saves) do
    Enum.map(links, fn link ->
      case link.type == "calls" && saves[link.from][link.to] do
        kind when is_binary(kind) ->
          %{link | attributes: Map.put(link.attributes, "saves", kind)}

        _ ->
          link
      end
    end)
  end

  defp with_usage(elements, done, cut, model, shared?) do
    done = done |> Map.values() |> Enum.sort_by(&Link.sort_key(&1.link))

    accesses =
      for(
        %{link: link, accesses: accesses} <- done,
        {dataset, kinds, sure} <- accesses,
        do: {dataset, {link.to, kinds, sure}}
      )
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))

    more =
      for field <- cut,
          dataset <- Map.get(model.followed_in, field, []),
          column = model.columns[{dataset, field}],
          do: {dataset, {column, nil, :more}}

    fields =
      for(
        %{link: link, fields: fields} <- done,
        {dataset, column, found} <- fields,
        do: {dataset, {column, link.to, found}}
      )
      |> Enum.concat(more)
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))

    used = used(accesses, fields, cut, model.same, shared?)

    Enum.map(elements, fn %Element{id: id} = element ->
      case used do
        %{^id => usage} -> %{element | attributes: Map.put(element.attributes, "usage", usage)}
        _ -> element
      end
    end)
  end

  # The usage of each dataset that has some, by its id.
  defp used(accesses, fields, cut, same, shared?) do
    datasets =
      for id <- Enum.uniq(Map.keys(accesses) ++ Enum.to_list(cut)),
          do: {id, accesses[id] || [], fields[id] || [], id in cut}

    # Each process gets a copy of `same`, which is small.
    used = &used(&1, same)
    used = if shared?, do: Parallel.stream(datasets, used), else: Enum.map(datasets, used)
    Map.new(used)
  end

  defp used({id, accesses, fields, more?}, same) do
    usage = %{
      "accesses" => accesses(accesses),
      "fields" => for(f <- by_field(fields), do: same(f, same[{id, f["field"]}])),
      "more" => more?
    }

    {id, Map.reject(usage, fn {_, value} -> value in [[], false] end)}
  end

  # With the other constants that stand for the same number or text of a column.
  defp same(found, nil), do: found
  defp same(found, same) when is_list(found), do: Enum.map(found, &same(&1, same))

  defp same(%{"static" => name} = value, same) when is_map_key(same, name),
    do: Map.put(value, "same", same[name])

  defp same(%{} = found, same), do: Map.new(found, fn {k, value} -> {k, same(value, same)} end)
  defp same(found, _same), do: found

  defp accesses(found) do
    for {{contract, kinds}, sure} <-
          Enum.group_by(found, &{elem(&1, 0), elem(&1, 1)}, &elem(&1, 2)) do
      {kept, ended} = Enum.split_with(sure, &match?({:kept, _, _}, &1))
      # Where the entry does not get to its end, only a write that stays counts.
      stays = for {:kept, place, true} when place != nil <- kept, do: %{"stays" => at(place)}

      %{"entry" => contract, "operations" => kinds}
      |> Map.merge(possibly(runs(ended, kept)))
      |> Map.merge(List.first(stays) || %{})
    end
    |> Enum.uniq()
    |> Enum.sort_by(&{&1["entry"], &1["operations"]})
  end

  defp runs([], [{:kept, place, _} | _]), do: {:possible, place && {"rejected", place}}

  defp runs(ended, _kept),
    do: if(:sure in ended, do: :sure, else: Enum.min_by(ended, &{&1 == {:possible, nil}, &1}))

  defp possibly(:sure), do: %{}
  defp possibly({:possible, nil}), do: %{"runs" => "possible"}

  defp possibly({:possible, why}), do: Map.put(why(why), "runs", "possible")

  defp why({reason, {function, _} = place}) when function != nil,
    do: %{"reason" => reason, "at" => at(place)}

  defp why({reason, _}), do: %{"reason" => reason}

  defp at({function, nil}), do: %{"function" => function}
  defp at({function, line}), do: %{"function" => function, "line" => line}

  defp by_field(found) do
    found
    |> Enum.group_by(&elem(&1, 0), &Tuple.delete_at(&1, 0))
    |> Enum.sort()
    |> Enum.map(fn {column, found} ->
      %{
        "field" => column,
        "changes" =>
          for({entry, {:change, from, to, sure}} <- found, do: change(entry, from, to, sure)),
        "needs" =>
          for(
            {entry, {:need, how, values}} <- found,
            do: %{"entry" => entry, how => values(values)}
          ),
        "open" =>
          for({entry, {:open, asked, set, why}} <- found, do: open(entry, asked, set, why)),
        "more" => {nil, :more} in found
      }
      |> Map.new(fn
        {key, list} when is_list(list) -> {key, list |> Enum.uniq() |> Enum.sort()}
        other -> other
      end)
      |> Map.reject(fn {_, value} -> value in [[], false] end)
    end)
  end

  defp change(entry, from, to, sure) do
    Map.merge(%{"entry" => entry, "from" => from_value(from), "to" => value(to)}, possibly(sure))
  end

  defp from_value({:any, []}), do: %{"any" => true}

  defp from_value({:any, constants}),
    do: %{"any" => true, "except" => values(constants)}

  defp from_value(value), do: value(value)

  defp open(entry, asked, set, why) do
    %{"entry" => entry, "asks" => values(asked), "sets" => values(set)}
    |> Map.merge(why(why))
    |> Map.reject(&match?({_, []}, &1))
  end

  # Values that differ in the code, such as two parameters, may both be unknown.
  defp values(values), do: values |> Enum.map(&value/1) |> Enum.uniq()

  defp value({:static, name}), do: %{"static" => name}
  defp value({:constant, text}), do: %{"constant" => text}
  defp value(:absent), do: %{"absent" => true}
  defp value(_open), do: %{"unknown" => true}
end
