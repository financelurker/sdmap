# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapReach.OriginsTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmapReach.{Chains, Origins}
  alias SdmapSdk.Link

  defp entry(entry, method, calls \\ nil), do: %{entry: entry, method: method, calls: calls}

  # Each method reads a table: what sets that off is what sets off the method.
  defp chains(steps, entries),
    do:
      Chains.of_calls(
        steps,
        entries,
        for(m <- methods(steps, entries), do: Link.new("reads", m, "t"))
      )

  defp methods(steps, entries) do
    called = for {from, to} <- steps, id <- [from | to], is_binary(id), do: id
    Enum.uniq(called ++ Enum.map(entries, & &1.method))
  end

  defp at(chains, method), do: Chains.at(chains, method, "t")

  defp found(methods, steps, entries) do
    chains = chains(steps, entries)

    for m <- methods, o = Origins.find(chains, at(chains, m), 50), into: %{} do
      {m, {found(o), o.cut}}
    end
  end

  defp found(origins),
    do: for(f <- origins.found, do: {f.entry, Enum.map(f.chain, &elem(&1, 0))})

  test "each entry comes by a shortest chain, the nearest first" do
    steps = %{"a" => ["b", "c"], "b" => ["d"], "c" => ["d", "a"], "e" => ["d"]}
    entries = [entry("GET /a", "a"), entry("GET /e", "e"), entry("job", "e")]

    assert found(["d", "a", "x"], steps, entries) == %{
             "a" => {[{"GET /a", ["a"]}], false},
             "d" =>
               {[{"GET /e", ["e", "d"]}, {"job", ["e", "d"]}, {"GET /a", ["a", "b", "d"]}], false},
             "x" => {[], false}
           }
  end

  test "what a dispatched call may run is one call away" do
    steps = %{"a" => [{"port", 1}], "b" => [{"port", 1}], {"port", 1} => ["one", "two"]}

    assert found(["one", "two"], steps, [entry("A", "a"), entry("B", "b")]) == %{
             "one" => {[{"A", ["a", "one"]}, {"B", ["b", "one"]}], false},
             "two" => {[{"A", ["a", "two"]}, {"B", ["b", "two"]}], false}
           }
  end

  test "an answer is cut only where an entry is left out" do
    steps = for i <- 1..60, into: %{}, do: {"c#{i}", ["m"]}
    entries = fn n -> for i <- 1..n, do: entry("e#{i}", "c#{i}") end

    assert {[_ | _] = all, false} = found(["m"], steps, entries.(50))["m"]
    assert length(all) == 50
    assert {[_ | _] = some, true} = found(["m"], steps, entries.(51))["m"]
    assert length(some) == 50
  end

  test "an entry goes on from a method only through the calls it names there" do
    steps = %{
      "csv" => ["run", "store"],
      "pdf" => ["run"],
      "run" => [{"write", 1}],
      {"write", 1} => ["csv.write", "pdf.write"],
      "store" => ["again"],
      "again" => ["pdf.write"]
    }

    entries = [
      entry("CSV", "csv", %{"run" => ["csv.write"]}),
      entry("PDF", "pdf", %{"run" => ["pdf.write"]})
    ]

    # The shortest way from `csv` to `pdf.write` does not serve it, a
    # longer one does.
    assert found(["csv.write", "pdf.write"], steps, entries) == %{
             "csv.write" => {[{"CSV", ["csv", "run", "csv.write"]}], false},
             "pdf.write" =>
               {[
                  {"PDF", ["pdf", "run", "pdf.write"]},
                  {"CSV", ["csv", "store", "again", "pdf.write"]}
                ], false}
           }
  end

  test "an entry leads to a contract only where it names that a method uses it" do
    steps = %{"run" => ["pack"]}
    uses = for t <- ["begun", "packed"], do: Link.new("writes", "run", t)

    named = %{{:uses, "run"} => ["packed"]}
    chains = Chains.of_calls(steps, [entry("waiting", "run", named), entry("start", "run")], uses)

    entries = &for(f <- Origins.find(chains, Chains.at(chains, "run", &1), 50).found, do: f.entry)
    assert entries.("begun") == ["start"]
    assert entries.("packed") == ["waiting", "start"]
  end

  test "each of many entries that name their calls gets to them" do
    n = 80
    ids = Enum.map(1..n, &String.pad_leading("#{&1}", 2, "0"))

    steps =
      Map.merge(
        %{"run" => [{"step", 1}], {"step", 1} => Enum.map(ids, &"s#{&1}")},
        Map.new(ids, &{"c#{&1}", ["run"]})
      )

    entries = for i <- ids, do: entry("e#{i}", "c#{i}", %{"run" => ["s#{i}"]})
    methods = Enum.map(ids, &"s#{&1}")
    all = found(methods, steps, entries)
    for i <- ids, do: assert(all["s#{i}"] == {[{"e#{i}", ["c#{i}", "run", "s#{i}"]}], false})
  end

  test "a step is possible where a dispatched call may run something else" do
    steps = %{"a" => [{"port", 1}, "c"], "c" => [{"own", 2}], {"port", 1} => ["one", "two"]}
    steps = Map.put(steps, {"own", 2}, ["two"])

    chain = fn entries, m ->
      chains = chains(steps, entries)
      Origins.find(chains, at(chains, m), 9).found
    end

    assert chain.([entry("A", "a")], "one") ==
             [%{entry: "A", chain: [{"a", false}, {"one", true}]}]

    assert chain.([entry("C", "c")], "two") ==
             [%{entry: "C", chain: [{"c", false}, {"two", false}]}]

    # The entry says which one runs.
    assert chain.([entry("A", "a", %{"a" => ["one"]})], "one") ==
             [%{entry: "A", chain: [{"a", false}, {"one", false}]}]
  end

  property "it finds what a search for each method alone finds, in any order of the input" do
    check all(
            seed <- StreamData.integer(1..1_000_000),
            limit <- StreamData.integer(1..6),
            max_runs: 300
          ) do
      :rand.seed(:exsss, {seed, 0, 0})
      {steps, entries} = random()
      methods = for i <- 1..12, do: "m#{i}"
      chains = chains(steps, entries)

      found =
        for m <- methods, into: %{} do
          shortest = alone(m, steps, entries)
          lengths = shortest |> Enum.map(fn {_entry, [way | _]} -> length(way) end) |> Enum.sort()

          origins = Origins.find(chains, at(chains, m), limit)
          assert origins.cut == length(lengths) > limit
          assert Enum.map(origins.found, &length(&1.chain)) == Enum.take(lengths, limit)
          found = found(origins)
          for {entry, chain} <- found, do: assert(chain in shortest[entry])
          assert found == Enum.uniq_by(found, &elem(&1, 0))
          {m, origins}
        end

      shuffled = Map.new(steps, fn {id, to} -> {id, Enum.shuffle(to)} end)
      again = chains(shuffled, Enum.shuffle(entries))
      for m <- methods, do: assert(Origins.find(again, at(again, m), limit) == found[m])
    end
  end

  # Calls among twelve methods, some dispatched, and entries, some of which
  # name calls.
  defp random do
    method = fn -> "m#{:rand.uniform(12)}" end
    groups = for i <- 1..2, into: %{}, do: {{"g", i}, Enum.uniq(for(_ <- 1..3, do: method.()))}

    calls =
      for _ <- 1..16,
          do: {method.(), Enum.random([method.(), method.(), Enum.random(Map.keys(groups))])}

    steps =
      calls |> Enum.uniq() |> Enum.group_by(&elem(&1, 0), &elem(&1, 1)) |> Map.merge(groups)

    entries =
      for i <- 1..8 do
        named = for _ <- 1..2, into: %{}, do: {method.(), [method.(), method.()]}
        entry("e#{i}", method.(), Enum.random([nil, nil, named]))
      end

    {steps, entries}
  end

  # The same question answered simply: for each entry, all of its shortest
  # ways among those without a loop.
  defp alone(method, steps, entries) do
    for e <- entries,
        [_ | _] = ways <- [ways(e.method, method, steps, e.calls || %{}, [])],
        into: %{} do
      least = ways |> Enum.map(&length/1) |> Enum.min()
      {e.entry, for(way <- ways, length(way) == least, do: Enum.reverse(way))}
    end
  end

  defp ways(to, to, _steps, _calls, above), do: [[to | above]]

  defp ways(from, to, steps, calls, above) do
    nexts =
      for step <- Map.get(steps, from, []),
          next <- if(is_tuple(step), do: steps[step], else: [step]),
          next not in [from | above],
          calls[from] == nil or next in calls[from],
          uniq: true,
          do: next

    Enum.flat_map(nexts, &ways(&1, to, steps, calls, [from | above]))
  end
end
