# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmapSpec.PatternPairsTest do
  # Counts the calls of the functions of a module, in every process.
  use ExUnit.Case, async: false
  use ExUnitProperties

  alias SdmapSpec.{Pattern, PatternPairs}

  doctest PatternPairs

  @segments ["a", "b", "ab", "ä", "{}", "*", "?", "a?", "a{}", "{}b", "*.c", "{}.c"] ++
              ["x${p}y", "${p}", "${a/b}", "**", ""]

  defp path do
    gen all(
          segments <- list_of(member_of(@segments), min_length: 1, max_length: 5),
          ending <- member_of(["", "/"])
        ) do
      Enum.join(segments, "/") <> ending
    end
  end

  defp http do
    gen all(method <- member_of(["GET", "POST", "ANY"]), path <- path()) do
      method <> " /" <> path
    end
  end

  defp file do
    gen all(root <- member_of(["", "/", "C:/"]), path <- path()) do
      root <> path
    end
  end

  defp all_pairs(technology, rows) do
    Enum.sort(
      for {a, as} <- rows,
          {b, bs} <- rows,
          a < b,
          basis = Pattern.best_overlap(technology, as, bs),
          do: {a, b, basis}
    )
  end

  defp rows(addresses), do: Enum.with_index(addresses, &{&2, List.wrap(&1)})

  property "the pairs of http are those of each two addresses" do
    check all(addresses <- list_of(http(), max_length: 30)) do
      rows = rows(addresses)
      assert PatternPairs.find("http", rows) == {:ok, all_pairs("http", rows)}
      assert PatternPairs.find("http", Enum.shuffle(rows)) == {:ok, all_pairs("http", rows)}
    end
  end

  property "the pairs of file are those of each two contracts, with several paths each" do
    # More contracts of such dense patterns can take the search too many steps.
    check all(contracts <- list_of(list_of(file(), max_length: 3), max_length: 10)) do
      rows = rows(contracts)
      assert PatternPairs.find("file", rows) == {:ok, all_pairs("file", rows)}
      assert PatternPairs.find("file", Enum.shuffle(rows)) == {:ok, all_pairs("file", rows)}
    end
  end

  property "between two lists, the pairs are those of each two addresses" do
    check all(
            {technology, address} <- member_of([{"http", http()}, {"file", file()}]),
            as <- list_of(address, max_length: 20),
            bs <- list_of(address, max_length: 20)
          ) do
      assert PatternPairs.between(technology, as, bs) == each_with_each(technology, as, bs)
      assert PatternPairs.between(technology, bs, as) == each_with_each(technology, bs, as)
    end
  end

  test "between two lists, all are compared where the search gives up" do
    {as, bs} = 150 |> crossing() |> Enum.map(fn {_, [address]} -> address end) |> Enum.split(150)
    as = ["GET /a200/x/p/y/d200" | as]
    assert PatternPairs.find("http", rows(as ++ bs)) == :too_many
    assert PatternPairs.between("http", as, bs) == each_with_each("http", as, bs)

    assert {"GET /a200/x/p/y/d200", "GET /a200/{}/p/{}/d200"} in PatternPairs.between(
             "http",
             as,
             bs ++ ["GET /a200/{}/p/{}/d200"]
           )
  end

  defp each_with_each(technology, as, bs) do
    Enum.sort(
      for a <- Enum.uniq(as), b <- Enum.uniq(bs), Pattern.overlap(technology, a, b), do: {a, b}
    )
  end

  test "an address without a method, and other technologies, meet nothing" do
    assert PatternPairs.find("http", rows(["/a", "/a", "GET /a"])) == {:ok, []}
    assert PatternPairs.find("kafka", rows(["orders", "orders"])) == {:ok, []}
  end

  test "addresses that begin with any segments are found from their end" do
    rows = rows(for i <- 1..200, do: "GET ${base}/r#{i}/{}")
    assert PatternPairs.find("http", rows) == {:ok, []}
    assert all_pairs("http", rows) == []
  end

  test "gives up where the beginnings and the ends of many addresses meet" do
    assert PatternPairs.find("http", crossing(200)) == :too_many
    assert PatternPairs.find("http", crossing(4)) == {:ok, []}
  end

  test "gives up on a file path of very many segments" do
    deep = String.duplicate("/a", 101)
    assert PatternPairs.find("file", rows([deep, "/b"])) == :too_many
    assert PatternPairs.find("http", rows(["GET " <> deep, "GET /b"])) == {:ok, []}
  end

  test "the calls for n addresses grow with n" do
    endpoints = fn i ->
      ["GET /api/r#{i}", "GET /api/r#{i}/{}", "POST /api/r#{i}/{}/x", "GET /{}/s#{i}/{}"]
    end

    files = fn i -> ["/out/f#{i}/{}.csv", "/in/f#{i}/{}.csv", "/out/log/r#{i}_{}.txt"] end

    assert growth("http", endpoints) < 2.5
    assert growth("file", files) < 2.5
  end

  # Two halves of which each address meets the first two and the last two
  # segments of each of the other half, but not the one between.
  defp crossing(n) do
    rows(Enum.flat_map(1..n, &["GET /a#{&1}/{}/p/{}/d#{&1}", "GET /{}/b#{&1}/q/e#{&1}/{}"]))
  end

  # How many times as many function calls 200 resources take as 100.
  defp growth(technology, addresses),
    do: count(technology, addresses, 200) / count(technology, addresses, 100)

  defp count(technology, addresses, n) do
    rows = rows(Enum.flat_map(1..n, addresses))
    # Only the functions of a loaded module are counted.
    Code.ensure_loaded!(PatternPairs)
    functions = {PatternPairs, :_, :_}
    :erlang.trace_pattern(functions, true, [:call_count])

    try do
      assert {:ok, _} = PatternPairs.find(technology, rows)

      Enum.sum_by(PatternPairs.module_info(:functions), fn {name, arity} ->
        {:call_count, n} = :erlang.trace_info({PatternPairs, name, arity}, :call_count)
        n
      end)
    after
      :erlang.trace_pattern(functions, false, [:call_count])
    end
  end
end
