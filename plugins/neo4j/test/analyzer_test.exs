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

  defp uses(%{contribution: c, names: names}, method, class \\ "Recommendations") do
    for l <- c.links,
        String.contains?(names[l.from].key, "#{class}##{method}("),
        do: {l.type, names[l.to].name, l.attributes}
  end

  test "applies to code that calls the driver or Neo4j-OGM, and to its classes" do
    {elements, _links} = jar_result()
    assert Analyzer.applies?(input(Enum.filter(elements, &(&1.type == "function"))))
    units = Enum.filter(elements, &(&1.type == "unit"))
    assert Analyzer.applies?(input(units))
    refute Analyzer.applies?(input(Enum.reject(units, &(&1.key =~ ".cinemas."))))
  end

  test "Cypher handed on is sure only if every way runs it", context do
    runs = fn method ->
      for {type, _, a} <- uses(context, method, "HandedQueries"),
          uniq: true,
          do: {type, a["runs"]}
    end

    for method <- ["sure", "both"],
        do: assert(Enum.sort(runs.(method)) == [{"reads", nil}, {"writes", nil}])

    for method <- ["possible", "caught"],
        do: assert(Enum.sort(runs.(method)) == [{"reads", "possible"}, {"writes", "possible"}])
  end

  test "Cypher in a transaction's lambda, a query of the driver and a query object", context do
    assert Enum.sort(uses(context, "lambda$similar$0")) ==
             for(n <- ~w/(:Movie) (:Person) [:ACTED_IN]/, do: {"reads", n, %{}})

    assert Enum.sort(uses(context, "rate")) == [
             {"reads", "(:Movie)", %{}},
             {"writes", "(:User)", %{}},
             {"writes", "[:RATED]", %{}}
           ]

    assert {"requests", "db.awaitIndexes", %{}} in uses(context, "clean")
  end

  test "a label from a caller is found there, as a heuristic", context do
    heuristic = %{"heuristic" => true}

    assert Enum.sort(uses(context, "clean")) == [
             {"reads", "(:Studio)", heuristic},
             {"requests", "db.awaitIndexes", %{}},
             {"writes", "(:Studio)", heuristic}
           ]

    assert uses(context, "delete") == []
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
             Enum.reject(again.enrichments, &Map.has_key?(&1.attributes, "stored_as"))
  end

  test "Cypher the code does not hold gives a warning without its text", context do
    assert [%{code: :unresolved_cypher, message: message}, _] = context.contribution.diagnostics
    assert message =~ ~r/Recommendations#run.* a Cypher query cannot be read \(line \d+\)\z/
  end

  defp cinemas(context, method) do
    for {type, to, attrs} <- uses(context, method, "Cinemas") do
      {type, to, for(v <- attrs["via"] || [], do: v["path"])}
    end
    |> Enum.sort()
  end

  defp graph(context, name),
    do: Enum.find(context.contribution.elements, &(&1.name == name)).attributes["graph"]

  test "Neo4j-OGM: loading reaches one relationship, or as far as the code says", context do
    near = [
      {"reads", "(:Chain)", ["ownedBy"]},
      {"reads", "(:Cinema)", []},
      {"reads", "(:Film)", ["screenings.film"]},
      {"reads", "[:OWNED_BY]", ["ownedBy"]},
      {"reads", "[:SCREENED_IN]", ["screenings"]}
    ]

    far = [{"reads", "(:Place)", ["ownedBy.place"]}, {"reads", "[:BASED_IN]", ["ownedBy.place"]}]
    assert cinemas(context, "find") == near
    assert cinemas(context, "findWithPlaces") == Enum.sort(near ++ far)

    assert cinemas(context, "count") == [
             {"reads", "(:Cinema)", []},
             {"reads", "(:OpenAirCinema)", []}
           ]
  end

  test "Neo4j-OGM: saving reaches all, deleting the own relationships", context do
    written = for {"writes", name, _} <- cinemas(context, "add"), do: name

    assert written ==
             ~w/(:Chain) (:Cinema) (:Film) (:Place) [:BASED_IN] [:OWNED_BY] [:SCREENED_IN]/

    assert cinemas(context, "rename") == [{"writes", "(:Cinema)", []}]

    assert cinemas(context, "close") == [
             {"writes", "(:Chain)", []},
             {"writes", "[:BASED_IN]", ["place"]}
           ]

    assert {"writes", "[:SCREENED_IN]", []} in cinemas(context, "screen")
    assert {"writes", "(:Film)", ["cinema.screenings.film", "film"]} in cinemas(context, "screen")
    assert {"writes", "(:Cinema)", ["cinema"]} in cinemas(context, "screen")
  end

  test "Neo4j-OGM: the Cypher after the class of the results", context do
    assert cinemas(context, "chains") ==
             for(n <- ~w/(:Chain) (:Cinema) [:OWNED_BY]/, do: {"reads", n, []})
  end

  test "Neo4j-OGM: an object of a class that is not known gives a warning", context do
    assert [_, %{code: :unresolved_entity, message: message}] = context.contribution.diagnostics
    assert message =~ ~r/Cinemas#remove.* no entity of the map \(line \d+\)\z/
  end

  test "Neo4j-OGM: what its classes are stored as", %{names: names} = context do
    assert graph(context, "(:Cinema)")["properties"] == [
             %{"name" => "cinema_name", "type" => "java.lang.String"},
             %{"name" => "seats", "type" => "int"}
           ]

    assert graph(context, "(:Film)")["identifier"] == ["title"]
    assert graph(context, "(:Chain)")["identifier"] == ["key"]
    refute Map.has_key?(graph(context, "(:Place)"), "identifier")

    assert graph(context, "[:SCREENED_IN]") == %{
             "kind" => "relationship",
             "properties" => [%{"name" => "time", "type" => "java.lang.String"}],
             "ends" => [
               %{"from" => "Film", "to" => "Cinema"},
               %{"from" => "Film", "to" => "OpenAirCinema"}
             ]
           }

    maps =
      for %{type: "maps"} = l <- context.contribution.links,
          names[l.from].name == "OpenAirCinema",
          do: {names[l.to].name, l.attributes["collection"]}

    assert Enum.sort(maps) == [
             {"(:Cinema)", nil},
             {"(:OpenAirCinema)", nil},
             {"[:OWNED_BY]", true},
             {"[:SCREENED_IN]", true}
           ]
  end

  test "Neo4j-OGM: its nodes are entities, also below an annotated class", context do
    stored =
      for %{attributes: %{"stored_as" => as}} = e <- context.contribution.enrichments,
          do: {context.names[e.element].name, as}

    assert {"OpenAirCinema", "entity"} in stored
    assert {"Cinema", "entity"} in stored
    refute List.keymember?(stored, "Screening", 0)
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
