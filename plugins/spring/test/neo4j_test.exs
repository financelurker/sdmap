# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.Neo4jTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  import SdmapSpring.TestHelper

  alias SdmapSpring.Analyzer

  @movie "io.sdmap.movies.Movie"

  setup_all do
    {:ok, contribution} = Analyzer.analyze(neo4j_app())
    %{contribution: contribution, names: names(contribution)}
  end

  defp names(contribution),
    do: Map.new(neo4j_app_elements() ++ contribution.elements, &{&1.id, &1})

  # The links of a method or class to the graph database, by name; the
  # lines of the calls are a test of their own.
  defp uses(context, from),
    do:
      for(
        {type, to, attributes} <- lined(context, from),
        do: {type, to, Map.drop(attributes, ["lines", "nodes"])}
      )

  defp lined(%{contribution: c, names: names}, from) do
    for l <- c.links,
        to = names[l.to],
        match?(%{"contract" => %{"technology" => "neo4j"}}, to.attributes),
        short(names[l.from].key) == from,
        do: {l.type, to.name, l.attributes}
  end

  defp short(key), do: key |> String.split("(") |> hd() |> String.replace("io.sdmap.movies.", "")

  defp graph(%{contribution: c}, name),
    do: Enum.find(c.elements, &(&1.name == name)).attributes["graph"]

  defp via(entity \\ @movie, paths),
    do: %{"via" => Enum.map(paths, &%{"entity" => entity, "path" => &1})}

  test "each label and relationship type is a dataset of the application", context do
    datasets =
      for %{type: "dataset"} = e <- context.contribution.elements,
          not (e.name =~ "Handed"),
          do: {e.attributes["contract"]["namespace"], e.name}

    assert Enum.sort(datasets) ==
             for(
               n <- ~w/(:City) (:Film) (:Movie) (:Person) (:User) (:Work) [:ACTED_IN] [:LIVES_IN]
                       [:PRODUCED_BY] [:RATED]/,
               do: {"io.sdmap:neo4j-app", n}
             )

    assert graph(context, "(:Movie)") == %{
             "kind" => "node",
             "identifier" => ["title"],
             "properties" => [
               %{"name" => "released", "type" => "java.lang.Integer"},
               %{"name" => "tagline", "type" => "java.lang.String"},
               %{"name" => "title", "type" => "java.lang.String"}
             ]
           }
  end

  test "a relationship knows its ends, and its properties from the class that holds it",
       context do
    assert graph(context, "[:ACTED_IN]") == %{
             "kind" => "relationship",
             "properties" => [%{"name" => "roles", "type" => "java.util.List<java.lang.String>"}],
             "ends" => for(l <- ~w(Film Movie Work), do: %{"from" => "Person", "to" => l})
           }

    assert graph(context, "(:Person)")["identifier"] == nil
    assert graph(context, "(:City)")["identifier"] == ["code"]
  end

  test "classes map to labels and relationship types", context do
    assert {"maps", "(:Film)",
            %{
              "fields" => [
                %{"field" => "description", "column" => "tagline"},
                %{"field" => "released", "column" => "released"},
                %{"field" => "title", "column" => "title"}
              ]
            }} in uses(context, "Movie")

    assert {"maps", "[:PRODUCED_BY]",
            %{
              "collection" => true,
              "fields" => [%{"field" => "producedBy", "column" => "PRODUCED_BY"}]
            }} in uses(context, "Movie")

    assert uses(context, "Role") == [
             {"maps", "[:ACTED_IN]", %{"fields" => [%{"field" => "roles", "column" => "roles"}]}}
           ]
  end

  test "the classes stored as nodes are entities, those of relationships are not", context do
    stored =
      for %{attributes: %{"stored_as" => as}} = e <- context.contribution.enrichments,
          do: {short(context.names[e.element].key), as}

    assert Enum.sort(stored) == for(n <- ~w(City Movie Person Work), do: {n, "entity"})
  end

  test "finding and saving an entity go along its relationships", context do
    expected = fn type ->
      [
        {type, "(:City)", via(["actors.person.city"])},
        {type, "(:Film)", %{}},
        {type, "(:Movie)", %{}},
        {type, "(:Person)", via(["actors.person", "others", "producedBy"])},
        {type, "(:Work)", %{}},
        {type, "[:ACTED_IN]", via(["actors", "actors.person.movies"])},
        {type, "[:LIVES_IN]", via(["actors.person.city"])},
        {type, "[:PRODUCED_BY]", via(["producedBy"])}
      ]
    end

    assert Enum.sort(uses(context, "MovieRepository#findByReleasedGreaterThan")) ==
             expected.("reads")

    assert Enum.sort(uses(context, "MovieRepository#save")) == expected.("writes")
    assert Enum.sort(uses(context, "Catalog#store")) == expected.("writes")
  end

  test "deleting takes the entity's own relationships with it", context do
    assert Enum.sort(uses(context, "MovieRepository#deleteByReleased")) == [
             {"writes", "(:Film)", %{}},
             {"writes", "(:Movie)", %{}},
             {"writes", "(:Work)", %{}},
             {"writes", "[:ACTED_IN]", via(["actors"])},
             {"writes", "[:PRODUCED_BY]", via(["producedBy"])}
           ]
  end

  test "projections and counts read only what they name", context do
    nodes = for l <- ~w/(:Film) (:Movie) (:Work)/, do: {"reads", l, %{}}
    assert Enum.sort(uses(context, "MovieRepository#findTitlesByReleased")) == nodes

    assert Enum.sort(uses(context, "MovieRepository#countByActorsPersonName")) ==
             Enum.sort([
               {"reads", "(:Person)", via(["actors.person"])},
               {"reads", "[:ACTED_IN]", via(["actors"])} | nodes
             ])

    assert uses(context, "Catalog#people") == [{"reads", "(:Person)", %{}}]

    # What the code does has the line of the call, a repository's method none.
    assert [{"reads", "(:Person)", %{"lines" => [line], "nodes" => [_]}}] =
             lined(context, "Catalog#people")

    assert is_integer(line) and line > 0

    for {_, _, attributes} <- lined(context, "MovieRepository#findTitlesByReleased"),
        do: refute(Map.has_key?(attributes, "lines"))

    assert uses(context, "Catalog#cities") == [{"reads", "(:City)", %{}}]
    # `found` gives a new one to `put`, which takes any object.
    assert uses(context, "Catalog#found") == [{"writes", "(:City)", %{}}]
    assert uses(context, "Catalog#put") == []
    assert uses(context, "Catalog#removeCity") == [{"writes", "(:City)", %{}}]
  end

  test "Cypher uses what it names", context do
    assert Enum.sort(uses(context, "MovieRepository#ofActor")) ==
             for(
               n <- ~w/(:Film) (:Movie) (:Person) (:Work) [:ACTED_IN]/,
               do: {"reads", n, %{}}
             )

    assert uses(context, "MovieRepository#see") == []

    assert Enum.sort(uses(context, "Catalog#inhabited")) == [
             {"reads", "(:City)", %{}},
             {"reads", "[:LIVES_IN]", %{}}
           ]

    assert uses(context, "Statistics#rank") == [{"requests", "gds.pageRank.stream", %{}}]
  end

  test "what a caller passes to assembled Cypher belongs to the caller", context do
    h = %{"heuristic" => true}

    # The method names the label itself, its caller the relationship.
    assert uses(context, "Statistics#remove") == [{"reads", "(:User)", h}]

    assert Enum.sort(uses(context, "Statistics#clear")) == [
             {"reads", "[:RATED]", h},
             {"writes", "[:RATED]", h}
           ]
  end

  test "a query the code does not hold gives a warning without its text", context do
    assert [%{code: :unresolved_cypher, message: message}] = context.contribution.diagnostics
    assert message =~ ~r/Statistics#run.* a Cypher query cannot be read \(line \d+\)\z/
  end

  property "the order of the elements does not matter", %{contribution: expected} do
    check all(seed <- integer(), max_runs: 5) do
      :rand.seed(:exsss, {seed, 0, 0})
      assert {:ok, ^expected} = Analyzer.analyze(neo4j_app(Enum.shuffle(neo4j_app_elements())))
    end
  end
end
