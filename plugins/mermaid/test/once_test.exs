# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

defmodule SdmapMermaid.OnceTest do
  # The calls of all processes count (`SdmapTest.CallCount`).
  use ExUnit.Case, async: false

  alias SdmapTest.CallCount
  alias SdmapUml.Effects

  defp input(views, shared) do
    {elements, links} = SdmapUml.TestHelper.sample_app(:raw)
    layers = elements |> Enum.flat_map(& &1.layers) |> Enum.uniq() |> Enum.sort()

    %SdmapSdk.Output.Input{
      name: "Sample app",
      sources: [%{id: "app", type: "jar", mode: :pinned, snapshot: String.duplicate("0", 64)}],
      elements: elements,
      links: links,
      shared: shared,
      views: for(n <- 1..views, do: %{name: "view #{n}", layers: layers, abstractions: []})
    }
  end

  defp render(input) do
    {:ok, files} = SdmapMermaid.render(input, %{})
    Map.new(files, fn {path, content} -> {path, IO.iodata_to_binary(content)} end)
  end

  test "reads the code of the map once, however many views and sequences it draws" do
    counts =
      for views <- [2, 4] do
        {_files, counts} = CallCount.by_function(Effects, fn -> render(input(views, true)) end)
        {counts[{Effects, :facts, 4}], counts[{Effects, :reached, 4}]}
      end

    assert [{1, reached}, {1, reached}] = counts
    assert reached > 0
  end

  test "draws the same beside each other as one after the other" do
    assert render(input(3, true)) == render(input(3, false))
  end
end
