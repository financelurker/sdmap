# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSimilarity.MatchTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmapSdk.{Element, Inferencer.Input, Link}
  alias SdmapSimilarity.Match

  defp file(type, path, patterns, namespace \\ nil) do
    concept = if type == "trigger", do: "trigger", else: "data"

    Element.new(type, "s", "#{type} #{namespace} #{path} #{Enum.join(patterns, ",")}",
      name: path,
      attributes: %{
        "contract" => SdmapSpec.Contract.attribute(concept, "file", namespace, path),
        "file" => %{"path" => path, "patterns" => patterns}
      }
    )
  end

  defp matches(a, b, basis),
    do: Link.new("matches", a.id, b.id, %{"heuristic" => true, "basis" => basis})

  defp infer(elements, links) do
    {:ok, result} = Match.infer(%Input{elements: elements, links: links, options: %{}})
    result.inferences
  end

  defp value(inferences, a, b),
    do: Enum.find(inferences, &(&1.elements == Enum.sort([a.id, b.id]))).value

  test "rates a pair by its basis and the constant segments both share" do
    written = file("dataset", "/exchange/invoices/", ["{}.xml"])
    watched = file("trigger", "/exchange/invoices/", ["*.xml"])
    out = file("dataset", "/out/orders/", ["{}.csv"])
    inbox = file("dataset", "/in/orders/", ["*.csv"])

    [first, second] =
      infer([written, watched, out, inbox], [
        matches(written, watched, "pattern"),
        matches(out, inbox, "suffix")
      ])
      |> Enum.sort_by(& &1.value)

    assert first.kind == "match"
    assert first.method == "pattern_rules"
    assert first.model == Match.model()
    assert first.elements == Enum.sort([out.id, inbox.id])
    assert first.value == 40

    assert first.attributes == %{
             "basis" => "suffix",
             "shared_segments" => 1,
             "namespace" => "none",
             "candidates" => 1
           }

    assert second.elements == Enum.sort([written.id, watched.id])
    assert second.value == 80
    assert second.attributes["shared_segments"] == 2
  end

  test "a shared namespace makes a meeting more likely, many candidates less" do
    a = file("dataset", "/data/", ["{}.csv"], "nas")
    b = file("dataset", "/data/", ["*.csv"], "nas")

    assert [%{value: 80, attributes: %{"namespace" => "equal"}}] =
             infer([a, b], [matches(a, b, "pattern")])

    hub = file("dataset", "/in/", [])
    others = for n <- 1..3, do: file("dataset", "/in/#{n}.csv", [])
    links = for o <- others, do: matches(hub, o, "pattern")
    inferences = infer([hub | others], links)

    # One segment in common (`in`), three candidates of the hub: 60 + 10 - 10.
    assert Enum.map(others, &value(inferences, hub, &1)) == [60, 60, 60]
    assert Enum.all?(inferences, &(&1.attributes["candidates"] == 3))
  end

  test "keeps the value between 0 and 100 and leaves out links without a known basis" do
    a = file("dataset", "/a/b/c/d/", ["e.csv"], "x")
    b = file("dataset", "/a/b/c/d/", ["{}.csv"], "x")
    c = file("dataset", "/z/", [])
    assert [%{value: 100}] = infer([a, b, c], [matches(a, b, "pattern"), matches(a, c, "other")])
  end

  test "has no options" do
    assert Match.validate_options(%{}) == :ok
    assert {:error, [{"/x", _}]} = Match.validate_options(%{"x" => 1})
  end

  property "does not depend on the order of its input" do
    elements = [
      file("dataset", "/exchange/invoices/", ["{}.xml"]),
      file("trigger", "/exchange/invoices/", ["*.xml"]),
      file("dataset", "/out/invoices/", []),
      file("dataset", "/data/invoices/", ["{}.txt"])
    ]

    [w, t, o, d] = elements

    links = [
      matches(w, t, "pattern"),
      matches(o, t, "suffix"),
      matches(o, w, "suffix"),
      matches(d, t, "suffix")
    ]

    expected = infer(elements, links)

    check all(seed <- integer(1..100_000)) do
      :rand.seed(:exsss, seed)
      assert infer(Enum.shuffle(elements), Enum.shuffle(links)) == expected
    end
  end
end
