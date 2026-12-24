# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapReactor.AnalyzerTest do
  use ExUnit.Case, async: true

  import SdmapReactor.TestHelper

  alias SdmapReactor.{Analyzer, Operators}

  @golden Path.expand("golden/pipeline-app.jsonl", __DIR__)
  @order "io.sdmap.pipelines.order.Order"

  # The chains of the methods of the app, by the method's name.
  defp chains(input) do
    {:ok, contribution} = Analyzer.analyze(input)
    names = Map.new(input.elements, &{&1.id, &1.name})

    for %{attributes: %{"steps" => steps}} = e <- contribution.enrichments,
        do: {names[e.element], steps}
  end

  test "marks each chain of a Mono or Flux" do
    chains = Map.new(chains(input()))
    assert chains |> Map.keys() |> Enum.sort() == ["importAll(Flux)", "pricedOrder(long)"]

    assert [%{"layer" => "reactor", "kind" => "chain", "later" => true} = mono] =
             chains["pricedOrder(long)"]

    assert {mono["elements"], mono["type"]} == {"optional", @order}

    assert mono["operators"] == [
             %{
               "node" => 5,
               "nodes" => [3, 4],
               "does" => "if_none_instead",
               "fails" => true,
               "elements" => "one",
               "type" => @order
             },
             %{
               "node" => 7,
               "nodes" => [6],
               "does" => "call_and_wait",
               "receives" => "one",
               "elements" => "optional",
               "type" => "io.sdmap.pipelines.pricing.Price"
             },
             %{
               "node" => 9,
               "nodes" => [8],
               "does" => "transform",
               "elements" => "optional",
               "type" => @order <> "Dto"
             },
             %{
               "node" => 11,
               "nodes" => [10],
               "does" => "on_error_instead",
               "error" => "TimeoutException",
               "elements" => "optional",
               "type" => @order <> "Dto"
             }
           ]

    assert [%{"elements" => "many", "type" => "java.lang.String"} = flux] =
             chains["importAll(Flux)"]

    item = "io.sdmap.pipelines.catalog.Item"

    assert for(o <- flux["operators"], do: {o["does"], o["limit"], o["elements"], o["type"]}) == [
             {"call_and_wait_at_once", 4, "many", item},
             {"keep_if", nil, "many", item},
             {"batch", 100, "many", "java.util.List<#{item}>"},
             {"call_and_wait_in_order", nil, "many", item},
             {"when_done", nil, "none", nil}
           ]
  end

  test "matches the golden file, which the web map's browser tests read" do
    {:ok, contribution} = Analyzer.analyze(input())

    actual =
      Enum.map_join(contribution.enrichments, fn e ->
        line = %{"enrich" => e.element, "layers" => e.layers, "attributes" => e.attributes}
        SdmapSpec.CanonicalJson.encode!(line) <> "\n"
      end)

    if System.get_env("SDMAP_UPDATE_GOLDEN") == "1", do: File.write!(@golden, actual)

    assert actual == File.read!(@golden),
           "golden file differs; run with SDMAP_UPDATE_GOLDEN=1 to update it and review the diff"
  end

  test "the order of the elements does not matter" do
    input = input()

    assert Analyzer.analyze(input) ==
             Analyzer.analyze(%{input | elements: Enum.reverse(input.elements)})
  end

  test "applies only to code that calls Mono or Flux or names one as a type" do
    input = input()
    assert Analyzer.applies?(input)
    others = Enum.reject(input.elements, &(&1.name in ["importAll(Flux)", "pricedOrder(long)"]))
    assert Analyzer.applies?(%{input | elements: others})
    assert chains(%{input | elements: others}) == []

    neither = Enum.reject(others, &(inspect(&1.attributes) =~ "reactor.core"))
    refute Analyzer.applies?(%{input | elements: neither})
  end

  test "says what a Mono and a Flux hold, where the code names them" do
    input = input()

    containers = fn input ->
      {:ok, contribution} = Analyzer.analyze(input)
      for %{attributes: %{"containers" => c}} <- contribution.enrichments, do: c
    end

    mono = %{"reactor.core.publisher.Mono" => %{"holds" => "one"}}
    flux = %{"reactor.core.publisher.Flux" => %{"holds" => "many"}}
    assert containers.(input) == [Map.merge(mono, flux)]

    only_mono = Enum.reject(input.elements, &(inspect(&1.attributes) =~ "Flux<"))
    assert containers.(%{input | elements: only_mono}) == [mono]
  end

  test "has no options" do
    assert Analyzer.validate_options(%{}) == :ok

    assert Analyzer.validate_options(%{"b" => 1}) ==
             {:error, [{"/b", "is not an option of the reactor analyzer"}]}
  end

  test "an operator is known by its class; others keep their name" do
    given = %{parameters: 1, calls: [], number: nil, class: nil}
    mono = "reactor.core.publisher.Mono"
    flux = "reactor.core.publisher.Flux"
    does = fn class, name -> class |> Operators.operator(name, given) |> elem(0) end

    assert does.(mono, "flatMap") == %{"does" => "call_and_wait"}
    assert does.(flux, "flatMap") == %{"does" => "call_and_wait_at_once"}
    assert does.(flux, "publishOn") == %{}

    assert Operators.role(mono, "just", "") == :start
    assert Operators.role(mono, "error", "") == nil
    assert Operators.role("com.x.Mono", "map", "") == nil

    collector = %{given | calls: [{"java.util.stream.Collectors", "toList"}]}
    assert {%{"does" => "collect_list"}, _} = Operators.operator(flux, "collect", collector)
  end
end
