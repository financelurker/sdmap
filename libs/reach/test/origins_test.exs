# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapReach.OriginsTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmapReach.Origins

  @limits %{entries: 50, depth: 12, waiting: 1000}

  defp entry(entry, method, calls \\ nil), do: %{entry: entry, method: method, calls: calls}

  defp found(methods, steps, entries, limits \\ @limits) do
    for {m, o} <- Origins.find(methods, steps, entries, limits), into: %{} do
      {m, {for(f <- o.found, do: {f.entry, f.chain}), o.cut}}
    end
  end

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

    # Thirteen calls up: an entry there is left out, a method is not.
    line = for i <- 1..20, into: %{}, do: {"l#{i}", ["l#{i - 1}"]}
    assert {[], false} = found(["l0"], line, [])["l0"]
    assert {[{"near", _}], false} = found(["l0"], line, [entry("near", "l12")])["l0"]
    assert {[], true} = found(["l0"], line, [entry("far", "l13")])["l0"]
    assert {[], true} = found(["l0"], line, [entry("far", "l20")])["l0"]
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

  test "each of many entries that name their calls gets to them, up to a bound" do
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

    some = found(methods, steps, entries, %{@limits | waiting: 60})
    assert some["s60"] == {[{"e60", ["c60", "run", "s60"]}], true}
    assert some["s61"] == {[], true}
  end

  property "it finds what a search for each method alone finds, in any order of the input" do
    check all(
            seed <- StreamData.integer(1..1_000_000),
            limits <-
              StreamData.fixed_map(%{
                entries: StreamData.integer(1..6),
                depth: StreamData.integer(0..5),
                waiting: StreamData.constant(1000)
              }),
            max_runs: 300
          ) do
      :rand.seed(:exsss, {seed, 0, 0})
      {steps, entries} = random()
      methods = for i <- 1..12, do: "m#{i}"
      expected = Map.new(methods, &{&1, alone(&1, steps, entries, limits)})
      assert found(methods, steps, entries, limits) == expected

      shuffled = Map.new(steps, fn {id, to} -> {id, Enum.shuffle(to)} end)
      assert found(Enum.shuffle(methods), shuffled, Enum.shuffle(entries), limits) == expected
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

  # The same question answered simply: for each entry, every way up without
  # a loop, the least by length and then by its methods from below.
  defp alone(method, steps, entries, limits) do
    all =
      for e <- entries,
          [_ | _] = ways <- [ways(e.method, method, steps, e.calls || %{}, [])] do
        {length, up} = ways |> Enum.map(&{length(&1), &1}) |> Enum.min()
        {length, up, e.entry}
      end
      |> Enum.sort()

    near = all |> Enum.filter(&(elem(&1, 0) - 1 <= limits.depth)) |> Enum.take(limits.entries)
    {for({_, up, id} <- near, do: {id, Enum.reverse(up)}), length(near) < length(all)}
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
