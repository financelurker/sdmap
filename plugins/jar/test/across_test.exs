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
        handed = Enum.count(c.links, &(&1.type == "calls" and &1.attributes["handed"]))
        assert handed >= 3 * n
      end)
    end

    {one, two} = {count.(4), count.(8)}
    assert two < 2.5 * one
  end
end
