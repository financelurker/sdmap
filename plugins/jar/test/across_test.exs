# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

defmodule SdmapJar.AcrossTest do
  # Counts the calls of the functions of modules, in every process.
  use ExUnit.Case, async: false

  import SdmapJar.TestHelper

  alias SdmapJar.{Across, Analyzer, Handed, Kept}
  alias SdmapJavaArchive.{Concurrent, Hierarchy, Passed}

  @core File.read!(Path.expand("fixtures/modules/modules-core.jar", __DIR__))
  @web File.read!(Path.expand("fixtures/modules/modules-web.jar", __DIR__))

  # The two modules in packages of their own: names of the same length stay
  # valid in a class file.
  defp modules(i) do
    for {id, jar} <- [{"core", @core}, {"web", @web}] do
      {:ok, files} = :zip.unzip(jar, [:memory])
      rename = &String.replace(&1, "sdmap/modules", "sdmap/module#{i}")
      files = for {name, content} <- files, do: {rename.("#{name}"), replaced(content, i)}
      {"#{id}#{i}", zip(files)}
    end
  end

  defp replaced(content, i),
    do: :binary.replace(content, "sdmap/modules", "sdmap/module#{i}", [:global])

  test "joining the sources grows with them" do
    count = fn n ->
      input = inputs(Enum.flat_map(1..n, &modules/1))

      SdmapTest.CallCount.total([Across, Handed, Kept, Concurrent, Hierarchy, Passed], fn ->
        {:ok, c} = Analyzer.analyze(input)

        tasks =
          for e <- c.elements, e.key =~ ~r/core\.\w+#run\(\)V$/, into: MapSet.new(), do: e.id

        assert Enum.count(c.links, &(&1.type == "calls" and &1.to in tasks)) >= 4 * n
      end)
    end

    {one, two} = {count.(4), count.(8)}
    assert two < 2.5 * one
  end

  test "steps over all classes run apart, and what one replaces is forgotten" do
    input = inputs(modules(1))
    test = self()

    # Each call in a process of its own, as in a build.
    apart = fn fun ->
      result = fun |> Task.async() |> Task.await()

      forget = fn ->
        send(test, {:forgotten, result})
        :ok
      end

      {result, forget}
    end

    whole = [
      {SdmapJavaArchive.Hierarchy, :new, 3},
      {SdmapJavaArchive.Endings, :apply, 3},
      {SdmapJavaArchive.Reflection, :resolve, 2},
      {SdmapJavaArchive.Objects, :mark, 2},
      {SdmapJavaArchive.Implied, :mark, 3},
      {SdmapJavaArchive.Quiet, :mark, 4},
      {SdmapJar.Across, :join, 3}
    ]

    {in_place, beside} = {callers(whole, input), callers(whole, %{input | apart: apart})}

    # The two sources and the joining: with `apart`, none of the processes that
    # keep what is found goes through all classes.
    assert in_place.kept == Enum.sort(whole)
    assert beside.kept == []
    assert beside.result == in_place.result

    # Of each source the parsed classes, then those of the first step.
    assert [_, _, _, _] = forgotten = for({:forgotten, result} <- flushed(:forgotten), do: result)

    assert [{[_ | _], _, _, _, _}, {[_ | _], _, _, _, _}] =
             Enum.filter(forgotten, &(tuple_size(&1) == 5))

    assert [{[_ | _], []}, {[_ | _], []}] = Enum.filter(forgotten, &(tuple_size(&1) == 2))
  end

  # What the analysis finds, and which of `functions` the processes that
  # analyze a source or all of them call themselves.
  defp callers(functions, input) do
    for {m, _, _} = f <- functions do
      Code.ensure_loaded!(m)
      :erlang.trace_pattern(f, true, [])
    end

    traced = fn ->
      :erlang.trace(self(), true, [:call, {:tracer, Process.whereis(__MODULE__)}])
    end

    Process.register(self(), __MODULE__)
    nested = fn _source -> traced.() && fn _done, _total, _unit -> :ok end end

    {:ok, result} =
      Task.await(
        Task.async(fn ->
          traced.()
          Analyzer.analyze(%{input | nested: nested}, max_concurrency: 2)
        end)
      )

    for f <- functions, do: :erlang.trace_pattern(f, false, [])
    Process.unregister(__MODULE__)
    called = for {:trace, _, :call, {m, f, args}} <- flushed(:trace), do: {m, f, length(args)}
    %{result: result, kept: called |> Enum.uniq() |> Enum.sort()}
  end

  defp flushed(kind) do
    receive do
      message when elem(message, 0) == kind -> [message | flushed(kind)]
    after
      100 -> []
    end
  end
end
