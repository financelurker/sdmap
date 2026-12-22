# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapNeo4j.AnalyzerTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  import SdmapNeo4j.TestHelper

  alias SdmapNeo4j.Analyzer
  alias SdmapSdk.Element

  setup_all do
    {:ok, contribution} = Analyzer.analyze(input())
    %{contribution: contribution, names: names(contribution)}
  end

  defp names(contribution),
    do: Map.new(elem(jar_result(), 0) ++ contribution.elements, &{&1.id, &1})

  defp uses(%{contribution: c, names: names}, method) do
    for l <- c.links,
        String.contains?(names[l.from].key, "Recommendations#" <> method),
        do: {l.type, names[l.to].name, l.attributes}
  end

  test "applies to code that calls the driver" do
    assert Analyzer.applies?(input())
    refute Analyzer.applies?(input(Enum.reject(elem(jar_result(), 0), &(&1.type == "function"))))
  end

  test "Cypher in a transaction's lambda, a query of the driver and a query object", context do
    assert Enum.sort(uses(context, "lambda$similar")) ==
             for(n <- ~w/(:Movie) (:Person) [:ACTED_IN]/, do: {"reads", n, %{}})

    assert Enum.sort(uses(context, "rate")) == [
             {"reads", "(:Movie)", %{}},
             {"writes", "(:User)", %{}},
             {"writes", "[:RATED]", %{}}
           ]

    assert uses(context, "clean") == [{"requests", "db.awaitIndexes", %{}}]
  end

  test "a label from a caller is found, as a heuristic", context do
    heuristic = %{"heuristic" => true}

    assert Enum.sort(uses(context, "delete")) == [
             {"reads", "(:Studio)", heuristic},
             {"writes", "(:Studio)", heuristic}
           ]
  end

  test "contracts belong to the application, with what the Cypher says", context do
    rated = Enum.find(context.contribution.elements, &(&1.name == "[:RATED]"))
    assert rated.attributes["contract"]["namespace"] == "io.sdmap:neo4j-app"

    assert rated.attributes["graph"] == %{
             "kind" => "relationship",
             "properties" => [%{"name" => "stars"}],
             "ends" => [%{"from" => "User", "to" => "Movie"}]
           }
  end

  test "what another analyzer found is linked to and completed", context do
    known =
      for %Element{} = e <- context.contribution.elements, e.name in ["[:RATED]", "(:Studio)"] do
        graph = Map.delete(e.attributes["graph"], "properties")
        %Element{e | attributes: %{e.attributes | "graph" => graph}}
      end

    {:ok, again} = Analyzer.analyze(input(elem(jar_result(), 0) ++ known))
    assert again.links == context.contribution.links
    refute Enum.any?(again.elements, &(&1.name in ["[:RATED]", "(:Studio)"]))

    assert [%{attributes: %{"graph" => %{"properties" => [%{"name" => "stars"}]}}}] =
             again.enrichments
  end

  test "Cypher the code does not hold gives a warning without its text", context do
    assert [%{code: :unresolved_cypher, message: message}] = context.contribution.diagnostics
    assert message =~ ~r/Recommendations#run.* a Cypher query cannot be read \(line \d+\)\z/
  end

  test "a broken JAR is reported" do
    input = %{input() | read: fn _, _ -> {:ok, "no zip"} end}
    assert {:ok, %{elements: [], diagnostics: [%{code: :invalid_jar}]}} = Analyzer.analyze(input)
  end

  test "has no options" do
    assert Analyzer.validate_options(%{}) == :ok

    assert Analyzer.validate_options(%{"x" => 1}) ==
             {:error, [{"/x", "is not an option of the neo4j analyzer"}]}
  end

  property "the order of the elements does not matter", %{contribution: expected} do
    check all(seed <- integer(), max_runs: 5) do
      :rand.seed(:exsss, {seed, 0, 0})
      elements = Enum.shuffle(elem(jar_result(), 0))
      assert {:ok, ^expected} = Analyzer.analyze(input(elements))
    end
  end
end
