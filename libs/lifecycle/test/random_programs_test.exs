# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapLifecycle.RandomProgramsTest do
  # Random programs, played through from every state of the record and with
  # every answer that the map does not tell, against what the map says.
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmapLifecycle.TestMap

  @statuses ~w(NEW PAID SHIPPED)
  @checks [:whole, :apart, :value, :this, :partly, :code]

  property "every run of a program is one that the map tells" do
    on = member_of([nil, nil, ["create"], ["update"], []])

    check all(program <- program(), on <- on, max_runs: 1_500) do
      opts = [status: if(on, do: %{"written_on" => on}), cascades: true]
      {usage, needs} = TestMap.usage(program, opts)
      plain = Map.new(program, fn {name, steps} -> {name, plain(steps)} end)
      runs = for start <- [:absent | @statuses], run <- runs(plain, start, on), do: {start, run}

      for {start, run} <- runs, do: assert_told(start, run, usage || %{}, needs)
      if usage, do: assert_sure(runs, usage)
    end
  end

  property "what surely runs and stays though an error follows is in a run that ends so" do
    check all(program <- program([:undo]), max_runs: 1_500) do
      # Which values lead to an exception is not what this asks.
      program =
        Map.new(program, fn {name, steps} -> {name, steps |> plain() |> unknown(name)} end)

      {usage, _} = TestMap.usage(program)

      accesses = if usage, do: usage["accesses"], else: []
      stays = for %{"stays" => _} = access <- accesses, access["runs"] == nil, do: access

      if stays != [] do
        worlds = for start <- [:absent | @statuses], do: world(start, true, nil)
        kept = program.main |> broken(worlds, program) |> Enum.flat_map(& &1.kept)

        for %{"operations" => kinds} <- stays,
            do: assert(Enum.any?(kinds, &(&1 in kept)), "#{inspect(kinds)} does not stay")
      end
    end
  end

  property "the order of the map does not matter" do
    check all(program <- program(), seed <- integer(), max_runs: 50) do
      shuffled = fn list -> Enum.sort_by(list, &:erlang.phash2({seed, &1})) end
      assert TestMap.usage(program, order: shuffled) == TestMap.usage(program)
    end
  end

  property "several processes find the same as one" do
    check all(program <- program(), max_runs: 200) do
      assert TestMap.usage(program, shared: true) == TestMap.usage(program)
    end
  end

  # ---- What the map says of a run ----

  defp assert_told(start, run, usage, needs) do
    for kind <- run.did do
      assert Enum.any?(usage["accesses"], &(&1["operations"] == [] or kind in &1["operations"])),
             "#{kind} is missing"
    end

    if run.ends == :returned do
      for need <- needs, do: assert(fits?(need, start), "#{start} is no value it runs after")

      # Of a record that is lost with what it consists of, the map tells the delete.
      if run.record != start and not run.lost?,
        do: assert(changes?(usage, start, run.record), inspect(run))
    end
  end

  defp fits?(_need, :absent), do: false
  defp fits?(%{"in" => values}, start), do: TestMap.constant(start) in values
  defp fits?(%{"not_in" => values}, start), do: TestMap.constant(start) not in values
  defp fits?(_need, _start), do: true

  defp changes?(usage, from, to) do
    fields = usage["fields"] || []
    changes = Enum.flat_map(fields, &(&1["changes"] || []))
    opens = Enum.flat_map(fields, &(&1["open"] || []))

    Enum.any?(changes, &(from?(&1["from"], from) and to?(&1["to"], to))) or
      Enum.any?(opens, &open?(&1, to)) or (to == :absent and possible?(usage, "delete"))
  end

  defp open?(open, to), do: to == :absent or Enum.any?(open["sets"] || [], &to?(&1, to))

  defp possible?(usage, kind),
    do: Enum.any?(usage["accesses"], &(kind in &1["operations"] and &1["runs"] == "possible"))

  defp from?(%{"any" => true} = any, from),
    do: from != :absent and TestMap.constant(from) not in (any["except"] || [])

  defp from?(%{"absent" => true}, from), do: from == :absent
  defp from?(value, from), do: from != :absent and value == TestMap.constant(from)

  defp to?(%{"unknown" => true}, _to), do: true
  defp to?(%{"absent" => true}, to), do: to == :absent
  defp to?(value, to), do: to != :absent and value == TestMap.constant(to)

  # What is not said to be only possible holds for every run that returns.
  defp assert_sure(runs, usage) do
    returned = for {start, %{ends: :returned} = run} <- runs, do: {start, run}

    for %{"operations" => kinds} = access <- usage["accesses"], access["runs"] == nil do
      assert Enum.all?(returned, fn {_, run} -> Enum.any?(kinds, &(&1 in run.did)) end),
             "#{inspect(kinds)} is not sure"
    end

    # What only comes before an exception is in no run that returns.
    {before, others} = Enum.split_with(usage["accesses"], &(&1["reason"] == "rejected"))
    others = Enum.flat_map(others, & &1["operations"])

    for %{"operations" => kinds} <- before, kind <- kinds, kind not in others do
      refute Enum.any?(returned, fn {_, run} -> kind in run.did end), "#{kind} may return"
    end

    for field <- usage["fields"] || [],
        %{"from" => from, "to" => to} = change <- field["changes"] || [],
        change["runs"] == nil,
        start <- [:absent | @statuses],
        from?(from, start) do
      ends = for {^start, run} <- returned, do: run.record
      assert from["any"] == nil or ends != [], "does not run from #{start}"
      assert Enum.all?(ends, &to?(to, &1)), "#{start} does not always become #{inspect(to)}"
    end
  end

  # ---- Programs ----

  # `more` are further steps of the function `main`.
  defp program(more \\ []) do
    before = [[], [], [{:merge, :b}], [{:call, :help, :b}], [{:loop, [{:save, :b}]}]]

    gen all(
          before <- member_of(before),
          several? <- boolean(),
          objects = if(several?, do: [:first, :second, :below, :either], else: [:first, :below]),
          main <-
            steps([:a, :b], [:help | for(o <- [:unknown | objects], do: {:work, o})], 3, more),
          help <- steps([:given], [], 2),
          first <- steps([:given], [], 1),
          second <- steps([:given], [], 1)
        ) do
      # Each object is there from the start, whatever the steps do with it.
      main = [{:make, :b, "NEW"}] ++ before ++ [{:find, :a} | main]
      program = %{main: main, help: help, first: first}
      if several?, do: Map.put(program, :second, second), else: program
    end
  end

  defp steps(vars, functions, depth, more \\ []) do
    v = member_of(vars)
    status = member_of(@statuses)

    simple = [
      {3, tuple({constant(:set), v, status})},
      {1, tuple({constant(:set_any), v, status})},
      {1, tuple({constant(:take), v})},
      {3, tuple({constant(:save), v})},
      {1, tuple({constant(:merge), v})},
      {1, tuple({constant(:delete), v})},
      {1, constant(:delete_id)},
      {1, member_of([:throw, :return])}
      | for(step <- more, do: {2, constant(step)})
    ]

    finds = if :a in vars, do: [{1, tuple({constant(:find), v})}], else: []

    calls =
      for f <- functions do
        case f do
          {:work, object} -> {1, tuple({constant(:work), constant(object), v})}
          _ -> {3, tuple({member_of([:call, :call, :hand, :run]), constant(f), v})}
        end
      end

    nested =
      if depth > 0 do
        inner = steps(vars, functions, depth - 1, more)
        tested = member_of([["NEW"], ["PAID"], ["SHIPPED"], ["NEW", "PAID"]])

        [
          {4, tuple({constant(:if), v, member_of([:in, :not_in]), tested, inner, inner})},
          {4, tuple({constant(:check), member_of(@checks), v, tested, inner, inner})},
          {1, tuple({constant(:hidden), inner, inner})},
          {1, tuple({constant(:maybe), inner, inner})},
          {1, tuple({constant(:loop), inner})},
          {2, tuple({constant(:try), inner, inner})}
          | for(step <- more, do: {4, tuple({constant(:try), inner, constant([step, :throw])})})
        ]
      else
        []
      end

    list_of(frequency(simple ++ finds ++ calls ++ nested), max_length: 4)
  end

  # ---- Playing them ----

  # All runs from a state of the record, with the objects of one session or not.
  # `on` tells which operations write the status, nil for both.
  defp runs(program, start, on) do
    for session? <- [true, false],
        run <- play(program.main, [world(start, session?, on)], program),
        run <- [
          run
          | if(run.takes == :saved,
              do: [%{did(run, "delete") | record: :absent, takes: :lost}],
              else: []
            )
        ],
        uniq: true do
      %{
        record: run.record,
        did: run.did,
        lost?: run.takes == :lost,
        ends: if(run.ends == :thrown, do: :thrown, else: :returned)
      }
    end
  end

  defp world(start, session?, on),
    do: %{
      record: start,
      objects: %{},
      vars: %{},
      outer: [],
      frames: [],
      did: [],
      # What it did that no rollback took back.
      kept: [],
      ends: nil,
      loaded: nil,
      # Whether the elements of an object were set, and that object may be saved:
      # the record may then be deleted with them when all is stored.
      takes: nil,
      session?: session?,
      on: on || ["create", "update"]
    }

  # What asks another function asks for the status, and maybe for more.
  defp plain(steps) when is_list(steps), do: Enum.map(steps, &plain/1)

  defp plain({:check, how, v, statuses, yes, no}) do
    {yes, no} = {plain(yes), plain(no)}
    {:if, v, :in, statuses, if(how == :partly, do: [{:hidden, yes, no}], else: yes), no}
  end

  defp plain({:maybe, yes, no}), do: {:hidden, plain(yes), plain(no)}

  defp plain(step) when is_tuple(step),
    do:
      step
      |> Tuple.to_list()
      |> Enum.map(&if(is_list(&1), do: plain(&1), else: &1))
      |> List.to_tuple()

  defp plain(step), do: step

  # The steps with only conditions that the map does not tell. A `try` has something that
  # throws, and another function than `main` may always return.
  defp unknown(steps, in_) when is_list(steps), do: Enum.map(steps, &unknown(&1, in_))
  defp unknown({:if, _v, _how, _values, yes, no}, in_), do: unknown({:hidden, yes, no}, in_)
  defp unknown({:hidden, yes, no}, in_), do: {:hidden, unknown(yes, in_), unknown(no, in_)}
  defp unknown({:loop, steps}, in_), do: {:loop, unknown(steps, in_)}

  # Whether a record is there is not either.
  defp unknown(delete, _in) when delete == :delete_id or elem(delete, 0) == :delete, do: :outside

  defp unknown({:try, steps, on}, in_),
    do: {:try, [{:hidden, [:throw], []} | unknown(steps, in_)], unknown(on, :handler)}

  defp unknown(:throw, in_) when in_ not in [:main, :handler], do: {:hidden, [:throw], []}
  # Of a rollback on the way to a normal end, the write tells (`persists`).
  defp unknown(:undo, in_) when in_ != :handler, do: :outside
  defp unknown(step, _in), do: step

  # The worlds in which an exception may leave the steps.
  defp broken(steps, worlds, program) do
    {_, all} =
      Enum.reduce(steps, {worlds, []}, fn step, {worlds, all} ->
        going = Enum.filter(worlds, &(&1.ends == nil))
        {play_all(step, going, program), Enum.uniq(broken_at(step, going, program) ++ all)}
      end)

    all
  end

  defp broken_at({:if, v, how, statuses, yes, no}, worlds, program) do
    {taken, others} = Enum.split_with(worlds, &taken?(&1, v, how, statuses))
    inside(taken, &broken(yes, &1, program)) ++ inside(others, &broken(no, &1, program))
  end

  defp broken_at({:hidden, yes, no}, worlds, program),
    do: inside(worlds, &(broken(yes, &1, program) ++ broken(no, &1, program)))

  defp broken_at({:loop, steps} = loop, worlds, program) do
    going = loop |> play_all(worlds, program) |> Enum.filter(&(&1.ends == nil))
    inside(going, &broken(steps, &1, program))
  end

  defp broken_at({:try, steps, handler}, worlds, program) do
    inside(worlds, fn worlds ->
      thrown = broken(steps, worlds, program)
      # The handler may be for another exception, but where it undoes all, none is told to stay.
      past = if inspect(handler) =~ ":undo", do: [], else: thrown
      past ++ broken(handler, Enum.map(thrown, &caught/1), program)
    end)
  end

  defp broken_at({call, function, v}, worlds, program) when call in [:call, :hand, :run] do
    worlds ++
      inside(worlds, fn worlds ->
        worlds = for w <- worlds, do: %{w | vars: %{given: w.vars[v]}}
        broken(program[function], worlds, program)
      end)
  end

  defp broken_at({:work, _object, v}, worlds, program) do
    for name <- [:first, :second],
        is_map_key(program, name),
        world <- broken_at({:call, name, v}, worlds, program),
        do: world
  end

  defp broken_at(:undo, _worlds, _program), do: []
  defp broken_at(_step, worlds, _program), do: worlds

  # Step by step, from all worlds at once and from equal ones only once.
  defp play(steps, worlds, program) do
    Enum.reduce(steps, worlds, fn step, worlds ->
      {going, ended} = Enum.split_with(worlds, &(&1.ends == nil))
      Enum.uniq(ended ++ play_all(step, going, program))
    end)
  end

  defp play_all({:if, v, how, statuses, yes, no}, worlds, program) do
    {taken, others} = Enum.split_with(worlds, &taken?(&1, v, how, statuses))
    inside(taken, &play(yes, &1, program)) ++ inside(others, &play(no, &1, program))
  end

  defp play_all({:hidden, yes, no}, worlds, program),
    do: inside(worlds, &(play(yes, &1, program) ++ play(no, &1, program)))

  # None, one or two times: more do nothing new to one record.
  defp play_all({:loop, steps}, worlds, program) do
    inside(worlds, fn worlds ->
      once = play(steps, worlds, program)
      worlds ++ once ++ play(steps, Enum.filter(once, &(&1.ends == nil)), program)
    end)
  end

  # A `return` alone throws none.
  defp play_all({:try, [:return | _], _handler}, worlds, program),
    do: play_all(:return, worlds, program)

  # An exception may come at any place, and the handler may be the one for it.
  defp play_all({:try, [], _handler}, worlds, _program), do: worlds

  defp play_all({:try, steps, handler}, worlds, program) do
    inside(worlds, &play(steps, &1, program)) ++
      inside(worlds, fn worlds ->
        broken =
          for w <- during(steps, worlds, program), w.ends != :returned, do: caught(w)

        play(handler, Enum.uniq(broken), program)
      end)
  end

  # An object that the map does not know may be of a class that it does not
  # hold, which does nothing here.
  defp play_all({:work, :unknown, v}, worlds, program),
    do: worlds ++ play_all({:work, :either, v}, worlds, program)

  defp play_all({:work, object, v}, worlds, program) do
    names = Map.get(%{below: [:first], either: [:first, :second]}, object, [object])

    for name <- names,
        is_map_key(program, name),
        done <- play_all({:call, name, v}, worlds, program),
        do: done
  end

  # Another object that holds the same, which is gone after the call.
  defp play_all({:hand, function, v}, worlds, program) do
    others = for w <- worlds, do: put_in(w.objects[:other], w.objects[w.vars[v]])

    called(function, worlds, & &1.vars[v], program) ++
      for done <- called(function, others, fn _ -> :other end, program) do
        %{done | objects: Map.delete(done.objects, :other)}
      end
  end

  defp play_all({call, function, v}, worlds, program) when call in [:call, :run],
    do: called(function, worlds, & &1.vars[v], program)

  defp play_all(step, worlds, _program),
    do: for(world <- worlds, next <- play_step(step, world), do: reachable(next))

  defp called(function, worlds, given, program) do
    inside(worlds, fn worlds ->
      worlds = for world <- worlds, do: %{world | vars: %{given: given.(world)}}

      for done <- play(program[function], worlds, program),
          do: %{done | ends: if(done.ends == :thrown, do: :thrown)}
    end)
  end

  # All worlds on the way through steps, the first ones included.
  defp during(steps, worlds, program) do
    {_, all} =
      Enum.reduce(steps, {worlds, worlds}, fn step, {worlds, all} ->
        going = Enum.filter(worlds, &(&1.ends == nil))
        done = play_all(step, going, program)
        {done, Enum.uniq(all ++ within(step, going, program) ++ done)}
      end)

    all
  end

  defp within({:if, v, how, statuses, yes, no}, worlds, program) do
    {taken, others} = Enum.split_with(worlds, &taken?(&1, v, how, statuses))
    inside(taken, &during(yes, &1, program)) ++ inside(others, &during(no, &1, program))
  end

  defp within({:hidden, yes, no}, worlds, program),
    do: inside(worlds, &during(yes, &1, program)) ++ inside(worlds, &during(no, &1, program))

  defp within({:loop, steps}, worlds, program) do
    once = play_all({:loop, steps}, worlds, program)
    inside(Enum.filter(once, &(&1.ends == nil)), &during(steps, &1, program))
  end

  defp within({:try, [], _handler}, _worlds, _program), do: []
  defp within({:try, [:return | _], _handler}, _worlds, _program), do: []

  defp within({:try, steps, handler}, worlds, program),
    do:
      inside(worlds, fn worlds ->
        first = during(steps, worlds, program)
        first ++ during(handler, Enum.map(first, &caught/1), program)
      end)

  defp within({call, function, v}, worlds, program) when call in [:call, :run] do
    inside(worlds, fn worlds ->
      worlds = for w <- worlds, do: %{w | vars: %{given: w.vars[v]}}
      during(program[function], worlds, program)
    end)
    |> Enum.map(&%{&1 | ends: nil})
  end

  defp within(_step, _worlds, _program), do: []

  defp taken?(world, v, how, statuses),
    do: world.objects[world.vars[v]] in statuses == (how == :in)

  # A handler knows the names from before the steps whose exceptions it catches.
  defp caught(%{frames: [{vars, _outer} | _]} = world), do: %{world | ends: nil, vars: vars}

  # Names given in a branch, loop or call end with it.
  defp inside(worlds, fun) do
    worlds =
      for %{vars: vars, outer: outer} = world <- worlds do
        refs = :ordsets.from_list(Map.values(vars))
        %{world | outer: :ordsets.union(outer, refs), frames: [{vars, outer} | world.frames]}
      end

    for %{frames: [{vars, outer} | frames]} = done <- worlds |> fun.() |> Enum.uniq(),
        do: reachable(%{done | vars: vars, outer: outer, frames: frames})
  end

  # Without the objects that no name has any more, so that more worlds are equal.
  defp reachable(world) do
    loaded = if world.session?, do: world.loaded
    used = [:other, loaded | Map.values(world.vars) ++ world.outer]
    %{world | objects: Map.take(world.objects, used), loaded: loaded}
  end

  defp play_step({:find, v}, world) do
    world = did(world, "read")

    cond do
      world.record == :absent -> [%{world | ends: :thrown}]
      world.session? and world.loaded != nil -> [put_in(world.vars[v], world.loaded)]
      true -> [object(world, v, world.record, &%{&1 | loaded: &2})]
    end
  end

  defp play_step({:make, v, status}, world),
    do: [object(world, v, status, fn world, _ -> world end)]

  defp play_step({:set, v, status}, world),
    do: [put_in(world.objects[world.vars[v]], status)]

  defp play_step({:take, _v}, world), do: [%{world | takes: world.takes || :set}]

  # It may be any object, or another one of the record, which is stored later
  # without an access that the map has.
  defp play_step({:set_any, _v, status}, world) do
    stored? = world.record != :absent and "update" in world.on
    stored = if stored?, do: [%{world | record: status}], else: []

    [world | stored] ++
      for(ref <- Map.keys(world.objects), do: put_in(world.objects[ref], status))
  end

  defp play_step({save, v}, world) when save in [:save, :merge] do
    kind = if world.record == :absent, do: "create", else: "update"

    record =
      cond do
        kind in world.on -> world.objects[world.vars[v]]
        kind == "create" -> :whatever_the_table_gives
        true -> world.record
      end

    [
      %{
        did(world, kind)
        | record: record,
          takes: world.takes && if(save == :save, do: :saved, else: world.takes)
      }
    ]
  end

  defp play_step({:delete, _v}, world), do: [%{did(world, "delete") | record: :absent}]
  defp play_step(:delete_id, world), do: [%{did(world, "delete") | record: :absent}]
  defp play_step(:undo, world), do: [%{world | kept: []}]
  defp play_step(:outside, world), do: [world]
  defp play_step(:throw, world), do: [%{world | ends: :thrown}]
  defp play_step(:return, world), do: [%{world | ends: :returned}]

  defp did(world, kind) do
    add = &:ordsets.add_element(kind, &1)
    %{world | did: add.(world.did), kept: add.(world.kept)}
  end

  defp object(world, v, status, loaded) do
    ref = Enum.find(0..map_size(world.objects), &(not is_map_key(world.objects, &1)))

    loaded.(
      %{world | objects: Map.put(world.objects, ref, status), vars: Map.put(world.vars, v, ref)},
      ref
    )
  end
end
