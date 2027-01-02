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

  test "steps over all classes run apart" do
    input = inputs(modules(1))

    whole = [
      {SdmapJavaArchive.Hierarchy, :new, 4},
      {SdmapJavaArchive.Endings, :apply, 4},
      {SdmapJavaArchive.Reflection, :resolve, 2},
      {SdmapJavaArchive.Objects, :mark, 2},
      {SdmapJavaArchive.Implied, :mark, 4},
      {SdmapJavaArchive.Quiet, :mark, 5},
      {SdmapJar.Across, :join, 3}
    ]

    {in_place, beside} = {callers(whole, input), callers(whole, %{input | apart: apart(self())})}

    # The two sources and the joining: with `apart`, none of the processes that
    # keep what is found goes through all classes.
    assert in_place.kept == Enum.sort(whole)
    assert beside.kept == []
    assert beside.result == in_place.result
  end

  test "what a step over all classes replaces is forgotten" do
    handed = File.read!(Path.expand("fixtures/handed-app/handed-app.jar", __DIR__))
    {:ok, _} = Analyzer.analyze(%{inputs([{"app", handed}]) | apart: apart(self())})

    # The parsed classes, then those of the first step: the process has left what replaces
    # them, which is as large, but not both.
    assert [{:parsed, _, _}, {:first_step, _, _}] =
             forgotten = for({:forgotten, one} <- flushed(:forgotten), do: one)

    for {_shape, size, left} <- forgotten, do: assert(left < 1.2 * size)
  end

  # Runs each call in a process of its own, as a build does. Here the caller gets a copy of
  # what it gives: once the caller has forgotten that, it must not hold it any longer.
  defp apart(test) do
    fn fun ->
      result = fun |> Task.async() |> Task.await()
      {shape, size} = {shape(result), :erts_debug.flat_size(result)}

      forget = fn ->
        :erlang.garbage_collect()
        {_, memory} = Process.info(self(), :garbage_collection_info)
        left = memory[:recent_size] + memory[:old_heap_size]
        send(test, {:forgotten, {shape, size, left}})
        :ok
      end

      {result, forget}
    end
  end

  defp shape(%{classes: [_ | _]}), do: :parsed
  defp shape({[%{methods: _} | _], []}), do: :first_step
  defp shape(_other), do: :other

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
