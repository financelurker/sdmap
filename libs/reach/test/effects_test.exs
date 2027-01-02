# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

defmodule SdmapReach.EffectsTest do
  # Counts the calls of functions, so nothing else may run beside it.
  use ExUnit.Case, async: false
  use ExUnitProperties

  alias SdmapReach.{CalleesFirst, Concurrent, Effects, Places}
  alias SdmapSdk.{Element, Link}
  alias SdmapTest.CallCount

  defp dataset(id, source \\ "s"), do: %{Element.new("dataset", source, id, name: id) | id: id}

  defp contract(id, technology),
    do: put_in(dataset(id).attributes["contract"], %{"technology" => technology})

  defp by_id(elements), do: Map.new(elements, &{&1.id, &1})
  defp calls(from, to), do: Link.new("calls", from, to)
  defp writes(from, to), do: Link.new("writes", from, to)

  defp own(links, by_id),
    do: for({method, link} <- Effects.leaving(links, by_id), do: {method, link.to, link})

  defp reached(links, by_id, follow \\ %{}),
    do: found(own(links, by_id), links, by_id, follow).by_method

  # `Effects.reached/4` with the effects as `own` names them.
  defp found(own, links, by_id, follow \\ %{}),
    do: [own] |> found_each(links, by_id, follow) |> hd()

  defp found_each(owns, links, by_id, follow) do
    numbered = Enum.map(owns, &Effects.numbered/1)
    reached = Effects.reached_each(Enum.map(numbered, & &1.own), links, by_id, follow)

    for {%{all: all}, found} <- Enum.zip(numbered, reached) do
      named = &named(&1, all)

      %{
        found
        | by_method: Map.new(found.by_method, fn {key, sets} -> {key, named.(sets)} end),
          entered:
            Map.new(found.entered, fn {method, each} ->
              {method, Map.new(each, fn {key, sets} -> {key, named.(sets)} end)}
            end)
      }
    end
  end

  defp named(sets, all) when is_tuple(sets),
    do: sets |> Tuple.to_list() |> Enum.map(&named(&1, all)) |> List.to_tuple()

  defp named(set, all), do: for(place <- Places.to_list(set), do: elem(all, place))

  test "code leaves the application where it requests, publishes, writes or reads data" do
    by_id = by_id([dataset("t"), %{Element.new("resource_file", "s", "f") | id: "f"}])

    kinds = [
      {"requests", "o"},
      {"publishes", "c"},
      {"writes", "t"},
      {"reads", "t"},
      {"reads", "?"}
    ]

    leaving = for {type, to} <- kinds, do: Link.new(type, "m", to)
    staying = [Link.new("reads", "m", "f"), Link.new("calls", "m", "n")]

    assert Effects.leaving(leaving ++ staying, by_id) == for(l <- leaving, do: {"m", l})
  end

  test "code that accesses data for some entities does so for the methods it runs for" do
    link = Link.new("writes", "stamp", "t", %{"entities" => ["Order"]})
    save = &%{"stamp" => [{"save", ["Order"], &1}, {"other", ["Item"], :always}]}

    assert Effects.leaving([link], %{}, save.(:always)) == [{"save", link}]
    assert [{"save", possible}] = Effects.leaving([link], %{}, save.(:possible))
    assert SdmapReach.runs(possible) == :possible
    assert Effects.leaving([link], %{}) == []
  end

  test "a method has the effects of all it calls, also in a circle; one without any is left out" do
    links = [
      calls("a", "b"),
      calls("b", "c"),
      calls("c", "b"),
      calls("a", "idle"),
      writes("a", "t1"),
      writes("b", "t2"),
      writes("c", "t3")
    ]

    assert reached(links, by_id(for t <- ~w(t1 t2 t3), do: dataset(t))) == %{
             "a" => {["t1"], ["t1", "t2", "t3"], {[], [], []}},
             "b" => {["t2"], ["t2", "t3"], {[], [], []}},
             "c" => {["t3"], ["t2", "t3"], {[], [], []}}
           }

    assert Effects.reached([], links, %{}) == %{
             by_method: %{},
             entered: %{},
             reading: MapSet.new()
           }
  end

  test "what intercepts a call counts for the call, not for the called method" do
    links = [calls("a", "b"), writes("b", "t"), writes("audit", "log")]
    intercepted = fn "a", "b" -> [{"b", :always}, {"audit", :possible}] end
    found = reached(links, by_id([dataset("t"), dataset("log")]), %{intercepted: intercepted})

    assert found["a"] == {[], ["log", "t"], {["log"], [], []}}
    key = {"b", intercepted.("a", "b")}
    assert found[key] == {["t"], ["log", "t"], {["log"], [], []}}
    assert found["b"] == {["t"], ["t"], {[], [], []}}
  end

  test "an effect is only possible unless a way of what surely runs leads to it" do
    links = [
      Link.new("calls", "a", "b", %{"dispatch" => true}),
      calls("a", "c"),
      Link.new("calls", "a", "d", %{"handed" => true}),
      writes("b", "t1"),
      writes("c", "t2"),
      writes("d", "t2"),
      writes("d", "t3"),
      Link.new("writes", "d", "t4", %{"runs" => "possible"})
    ]

    by_id = by_id(for t <- ~w(t1 t2 t3 t4), do: dataset(t))
    # The call by dispatch reaches one of two.
    found = reached(links, by_id, %{reached: %{{"a", "b"} => ["b", "e"]}})

    assert found["a"] == {[], ["t1", "t2", "t3", "t4"], {["t1", "t3", "t4"], [], []}}
    assert found["d"] == {["t2", "t3", "t4"], ["t2", "t3", "t4"], {["t4"], [], []}}
  end

  test "what a method writes is only possible where a call in a transaction that only reads runs it" do
    links = [
      Link.new("calls", "reader", "save", %{"persists" => "possible"}),
      calls("writer", "save"),
      calls("save", "log"),
      Link.new("reads", "save", "t"),
      writes("save", "t"),
      writes("save", "f"),
      writes("log", "l")
    ]

    # A file is written all the same, whatever becomes of the transaction.
    by_id = by_id([contract("t", "sql"), contract("l", "sql"), contract("f", "file")])
    own = for {m, l} <- Effects.leaving(links, by_id), do: {m, {l.type, l.to}, l}
    intercepted = &if({&1, &2} == {"reader", "save"}, do: [{"save", :always}])

    # So is what runs at the write, such as a callback.
    at_write =
      for {"save", _, %{type: "writes", to: "t"} = l} <- own,
          do: {"save", l, {"callback", :always}}

    callback = {"callback", {"writes", "c"}, writes("callback", "c")}
    found = found([callback | own], links, by_id, %{callbacks: at_write}).by_method
    assert {_, _, {[{"writes", "c"}, {"writes", "t"}], [], []}} = found["reader"]
    assert {_, _, {[], [], []}} = found["writer"]

    itself = &if({&1, &2} == {"reader", "save"}, do: [{{:own, "save"}, :always}])
    found = found(own, links, by_id, %{intercepted: itself}).by_method
    assert {_, _, {[{"writes", "t"}], [], []}} = found["reader"]

    for follow <- [%{}, %{intercepted: intercepted}] do
      assert %{by_method: found, reading: reading} = found(own, links, by_id, follow)
      assert reading == MapSet.new([{"reader", "save"}])
      assert {_, all, {[{"writes", "t"}], [], []}} = found["reader"]
      assert all == [{"reads", "t"}, {"writes", "f"}, {"writes", "l"}, {"writes", "t"}]
      assert {_, ^all, {[], [], []}} = found["writer"]
      assert {_, ^all, {[], [], []}} = found["save"]
    end
  end

  property "what a method surely or always causes is what such calls lead to" do
    methods = Enum.map(0..5, &"m#{&1}")
    grade = member_of([:always, :conditional, :possible])
    waits = member_of([nil, nil, true, false, "started"])
    way = tuple({member_of(methods), member_of(methods), grade, waits})
    effect = tuple({member_of(methods), member_of(~w(t0 t1 t2)), grade})

    check all(calls <- list_of(way, max_length: 12), effects <- list_of(effect, max_length: 8)) do
      runs = &if(&1 == :possible, do: %{"runs" => "possible"}, else: %{})
      calls = Enum.uniq_by(calls, fn {from, to, _grade, _waits} -> {from, to} end)
      effects = Enum.uniq_by(effects, fn {from, to, _grade} -> {from, to} end)
      started = calls
      calls = for {from, to, grade, _waits} <- calls, do: {from, to, grade}

      links =
        for({from, to, grade} <- calls, do: Link.new("calls", from, to, runs.(grade))) ++
          for {from, to, grade} <- effects, do: Link.new("writes", from, to, runs.(grade))

      conditional =
        for {type, ways} <- [{"calls", calls}, {"writes", effects}],
            {from, to, :conditional} <- ways,
            into: %{},
            do: {{type, from, to}, true}

      by_id =
        by_id(
          for(t <- ~w(t0 t1 t2), do: dataset(t)) ++
            for(m <- methods, do: parallel(m, for({^m, to, _, w} <- started, do: {to, w})))
        )

      found = reached(links, by_id, %{conditional: conditional})

      for m <- methods do
        caused = fn grades ->
          kept = fn list -> for {a, b, grade} <- list, grade in grades, do: {a, b} end
          there = behind([m], kept.(calls), [])
          for {from, to} <- kept.(effects), from in there, uniq: true, do: to
        end

        {_direct, all, {possible, conditional, later}} = Map.get(found, m, {[], [], {[], [], []}})
        assert all == Enum.sort(caused.([:always, :conditional, :possible]))
        assert all -- possible == Enum.sort(caused.([:always, :conditional]))
        assert (all -- possible) -- conditional == Enum.sort(caused.([:always]))

        now = fn grades ->
          ways = for {from, to, grade, waits} <- started, grade in grades, do: {from, to, waits}
          there = at_once([{m, false}], ways, [])
          for {from, to, grade} <- effects, grade in grades, from in there, do: to
        end

        assert later ==
                 ((caused.([:always]) -- now.([:always])) ++
                    (conditional -- now.([:always, :conditional])) ++
                    (possible -- now.([:always, :conditional, :possible])))
                 |> Enum.sort()
      end
    end
  end

  # A method that calls others, each as `t:SdmapReach.Concurrent.waits/0` says.
  defp parallel(name, calls) do
    {nodes, _next} =
      Enum.flat_map_reduce(calls, 0, fn {to, waits}, i ->
        call = %{"kind" => "call", "method" => to}
        start = %{"kind" => "call", "method" => "run", "handed" => [to], "parallel" => true}
        wait = %{"kind" => "call", "method" => "get", "waits_for" => [i]}

        nodes =
          case waits do
            nil -> [call]
            "started" -> [call, wait]
            true -> [start, wait]
            false -> [start]
          end

        {nodes, i + length(nodes)}
      end)

    attributes = %{"control_flow" => %{"nodes" => nodes, "edges" => []}}
    %{Element.new("function", "s", name, attributes: attributes) | id: name}
  end

  # The methods that run while the first one waits, of the way with what it waits for.
  defp at_once([], _ways, seen), do: Enum.map(seen, &elem(&1, 0))

  defp at_once([{m, waited} = at | rest], ways, seen) do
    next =
      for {^m, to, waits} <- ways,
          {[], waited} <- [Concurrent.along({[], waited}, waits)],
          at not in seen,
          do: {to, waited}

    at_once(next ++ rest, ways, if(at in seen, do: seen, else: [at | seen]))
  end

  defp behind([], _calls, seen), do: seen

  defp behind([m | rest], calls, seen) do
    if m in seen,
      do: behind(rest, calls, seen),
      else: behind(for({^m, to} <- calls, do: to) ++ rest, calls, [m | seen])
  end

  test "what a framework runs in another thread, and a request without waiting, happen later" do
    links = [calls("a", "b"), calls("a", "c"), writes("b", "t"), writes("c", "u")]
    ask = Link.new("requests", "a", "o", %{"synchronous" => false})
    aspect = %{"aspect" => %{"concerns" => ["async"]}}
    async = %{Element.new("component", "s", "aspect async", attributes: aspect) | id: "async"}
    by_id = by_id([dataset("t"), dataset("u"), contract("o", "grpc"), async])
    intercepted = fn _from, to -> if to == "b", do: [{"b", :always}, {"async", :always}] end

    found = reached([ask | links], by_id, %{intercepted: intercepted})
    assert found["a"] == {["o"], ["o", "t", "u"], {[], [], ["o", "t"]}}
    # Nothing in the method itself happens later.
    assert found["b"] == {["t"], ["t"], {[], [], []}}
  end

  test "code that runs at a link counts for the method, by side where that goes on" do
    [before, later] = links = [writes("round", "t1"), writes("round", "t2")]
    links = links ++ [writes("stamp", "log")]
    side = fn link -> if link == before, do: [:ahead], else: [:behind] end
    follow = %{steps: [{"round", later, {"stamp", :always}}], sides: %{"round" => side}}
    found = reached(links, by_id(for t <- ~w(t1 t2 log), do: dataset(t)), follow)

    assert found["round"] == {["t1", "t2"], ["log", "t1", "t2"], {[], [], []}}
    assert found[{:ahead, "round"}] == {["t1"], ["t1"], {[], [], []}}
    assert found[{:behind, "round"}] == {["t2"], ["log", "t2"], {[], [], []}}
  end

  test "several lists of effects are found as each alone" do
    op = %{Element.new("operation", "s", "o") | id: "o"}
    method = %{Element.new("function", "s", "in") | id: "in"}
    by_id = by_id([contract("t", "sql"), dataset("u"), op, method])
    read_only = %Link{calls("a", "b") | attributes: %{"persists" => "possible"}}
    serves = Link.new("exposes", "in", "o", %{"calls" => %{"a" => ["b"]}})

    links = [calls("in", "a"), read_only, calls("a", "c"), calls("c", "a"), serves]
    links = links ++ [writes("b", "t"), writes("c", "u"), Link.new("reads", "c", "t")]
    all = own(links, by_id)
    {some, others} = Enum.split_with(all, fn {_method, to, _link} -> to == "t" end)

    [found, rest, none] = found_each([some, others, []], links, by_id, %{})

    assert Map.delete(found, :entered) ==
             Map.delete(found(some, links, by_id), :entered)

    assert rest.by_method == found(others, links, by_id).by_method
    assert none.by_method == %{}
    assert found.entered["in"]["a"] == {["t"], {["t"], [], []}}
    assert rest.entered["in"]["a"] == {[], {[], [], []}}
    # What any of the lists writes, a transaction that only reads may lose.
    assert MapSet.to_list(rest.reading) == [{"a", "b"}]
  end

  test "the work and the room for the effects of n methods grow with n" do
    count = fn n ->
      # Each method calls the next one in its group of ten and writes a table.
      by_id = by_id(for i <- 1..n, do: dataset("t#{i}"))
      writes = for i <- 1..n, do: writes("m#{i}", "t#{i}")
      links = writes ++ for i <- 1..n, rem(i, 10) != 0, do: calls("m#{i}", "m#{i + 1}")
      %{own: own} = links |> own(by_id) |> Effects.numbered()
      size = :erts_debug.flat_size(Effects.reached(own, links, by_id))

      {CallCount.total([Effects, CalleesFirst, Places], fn ->
         Effects.reached(own, links, by_id)
       end), size}
    end

    [{once, size}, {twice, size2}] = Enum.map([1_000, 2_000], count)
    assert twice < 2.2 * once
    assert size2 < 2.2 * size
  end

  test "the work for n entries that run the same n methods grows with n" do
    count = fn n ->
      entries = for i <- 1..n, do: %{Element.new("function", "s", "in#{i}") | id: "in#{i}"}

      contracts =
        for i <- 1..n, do: %{Element.new("operation", "s", "o#{i}") | id: "o#{i}"}

      by_id = by_id([dataset("t"), dataset("u") | entries ++ contracts])
      named = &%{"calls" => %{"in#{&1}" => ["m1"]}}

      links =
        for i <- 1..n,
            link <- [
              Link.new("exposes", "in#{i}", "o#{i}", named.(i)),
              calls("in#{i}", "m1"),
              calls("in#{i}", "other"),
              calls("m#{i}", "m#{i + 1}")
            ],
            do: link

      links = [writes("m#{n}", "t"), writes("other", "u") | links]
      %{own: own} = links |> own(by_id) |> Effects.numbered()
      modules = [Effects, SdmapReach.Entries, CalleesFirst, Places]

      CallCount.total(modules, fn ->
        %{entered: entered, by_method: by_method} = Effects.reached(own, links, by_id)
        # For its entry, a method runs only what the entry names. The methods behind it
        # do the same for all.
        assert entered["in1"] == %{"in1" => {[{0, 1}], {[], [], []}}}
        assert {[], [{0, 3}], _unsure} = by_method["in1"]
      end)
    end

    assert count.(400) < 2.2 * count.(200)
  end

  test "the work for effects in threads of their own grows with the methods" do
    count = fn n ->
      # Each method starts the next one in a thread, and waits for every second one.
      methods =
        for i <- 1..n do
          starts = %{"kind" => "call", "handed" => ["m#{i + 1}"], "parallel" => true}
          waits = %{"kind" => "call", "waits_for" => if(rem(i, 2) == 0, do: [1], else: [])}
          nodes = [%{"kind" => "initial"}, Map.put(starts, "from", [%{"node" => 1}]), waits]
          edges = for j <- 1..2, do: %{"from" => j - 1, "to" => j}
          flow = %{"nodes" => nodes, "edges" => edges}
          m = Element.new("function", "s", "m#{i}", attributes: %{"control_flow" => flow})
          %{m | id: "m#{i}"}
        end

      by_id = by_id(methods ++ for(i <- 1..n, do: dataset("t#{i}")))
      writes = for i <- 1..n, do: writes("m#{i}", "t#{i}")
      links = writes ++ for i <- 1..n, rem(i, 10) != 0, do: calls("m#{i}", "m#{i + 1}")
      %{own: own} = links |> own(by_id) |> Effects.numbered()

      CallCount.total([Effects, SdmapReach.Concurrent, CalleesFirst, Places], fn ->
        %{by_method: by_method} = Effects.reached(own, links, by_id)
        # Only behind `m1` nobody waits.
        assert {_, _, {_, _, later}} = by_method["m1"]
        assert Places.size(later) == 9
      end)
    end

    assert count.(2_000) < 2.2 * count.(1_000)
  end
end
