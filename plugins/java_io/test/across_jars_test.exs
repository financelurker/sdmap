# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaIo.AcrossJarsTest do
  use ExUnit.Case, async: true

  import SdmapJavaIo.TestHelper

  alias SdmapJavaIo.Analyzer
  alias SdmapSdk.Element

  # The input with every second class, and those inside it, in the JAR `core`, which the
  # application bundles.
  defp split(%{elements: elements, sources: [source]} = input) do
    outer = &(&1 |> String.split(["$", "#"]) |> hd())
    classes = for %{type: "unit", key: key} <- elements, uniq: true, do: outer.(key)
    moved = classes |> Enum.sort() |> Enum.take_every(2) |> MapSet.new()
    app = Enum.find(elements, &(&1.type == "artifact"))
    attributes = Map.put(Map.take(app.attributes, ["layout"]), "sha256", "c0")
    core = Element.new("artifact", "core", "artifact", attributes: attributes)

    library =
      Element.new("library", "app", "core", parent: app.id, attributes: %{"sha256" => "c0"})

    split =
      for %{type: type, key: key} = e <- elements do
        if type in ["unit", "function"] and outer.(key) in moved,
          do: %{e | source: "core"},
          else: e
      end

    %{input | sources: [source, %{source | id: "core"}], elements: [core, library | split]}
  end

  # What the analyzer says, by the keys of the elements.
  defp said(input) do
    {:ok, c} = Analyzer.analyze(input)
    keys = Map.new(input.elements ++ c.elements, &{&1.id, &1.key})
    links = for l <- c.links, do: {l.type, keys[l.from], keys[l.to], l.attributes}

    {Enum.sort(links), Enum.sort(for e <- c.elements, do: {e.type, e.key, e.attributes}),
     Enum.sort(for d <- c.diagnostics, do: {d.code, d.message})}
  end

  test "files are the same with half of the classes in another JAR" do
    whole = input()
    read = fn _source, "artifact" -> {:ok, app()} end
    assert {[_ | _], _, _} = said(whole)
    assert said(split(%{whole | read: read})) == said(whole)
  end
end
