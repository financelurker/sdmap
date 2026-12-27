# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCypher.ContractsTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmapCypher.Contracts
  alias SdmapSdk.Element

  doctest Contracts

  @home Element.new("artifact", "app", "artifact", name: "app", attributes: %{})

  defp element(fact), do: Contracts.element(@home, "io.sdmap:app", fact)

  test "a label and a relationship type are datasets, a procedure is an operation" do
    ends = [{"User", "Movie"}, {"User", nil}, {nil, nil}]
    rated = element({{:relationship, "RATED"}, %{ends: ends, properties: [{"stars", nil}]}})

    assert {rated.type, rated.name, rated.parent} == {"dataset", "[:RATED]", @home.id}

    assert rated.attributes["graph"] == %{
             "kind" => "relationship",
             "properties" => [%{"name" => "stars"}],
             "ends" => [%{"from" => "User"}, %{"from" => "User", "to" => "Movie"}]
           }

    rank = element({{:procedure, "gds.pageRank.stream"}, %{}})
    assert {rank.type, rank.name} == {"operation", "gds.pageRank.stream"}
    refute Map.has_key?(rank.attributes, "graph")

    assert element({{:node, "Movie"}, %{}}).attributes["contract"] ==
             SdmapSpec.Contract.attribute("data", "neo4j", "io.sdmap:app", "(:Movie)")
  end

  property "merging joins what several facts say, in any order" do
    elements = [
      element({{:node, "Movie"}, %{properties: [{"title", nil}, {"seen", nil}]}}),
      element({{:node, "Movie"}, %{properties: [{"title", "String"}], identifier: ["title"]}}),
      element({{:procedure, "db.labels"}, %{}}),
      element({{:procedure, "db.labels"}, %{}})
    ]

    check all(shuffled <- shuffle(elements)) do
      merged = Contracts.merge(shuffled)
      assert merged == Contracts.merge(elements)
      assert [movie] = for(%{type: "dataset"} = e <- merged, do: e)
      assert length(merged) == 2

      assert movie.attributes["graph"] == %{
               "kind" => "node",
               "identifier" => ["title"],
               "properties" => [%{"name" => "seen"}, %{"name" => "title", "type" => "String"}]
             }
    end
  end

  test "links of the same kind are one, with what each says" do
    method = Element.new("function", "app", "f", name: "f", attributes: %{})
    movie = {:node, "Movie"}
    via = &%{"via" => [%{"entity" => "Movie", "path" => &1}]}

    links =
      for attrs <- [via.("b"), via.("a"), %{"heuristic" => true}], type <- ["reads", "writes"] do
        {type, method, movie, attrs}
      end

    {[element], [reads, writes]} =
      Contracts.contribution([{@home, "io.sdmap:app"}], [{movie, %{}}], links)

    assert reads.to == element.id
    assert %{"named" => true, "via" => [%{"path" => "a"}, %{"path" => "b"}]} = reads.attributes
    assert writes.attributes == %{}

    # The calls that the accesses were found at stay, sorted: the nodes
    # only if all are known.
    joined = fn found ->
      links = for attrs <- found, do: {"reads", method, movie, attrs}
      {_, [reads]} = Contracts.contribution([{@home, "io.sdmap:app"}], [{movie, %{}}], links)
      reads.attributes
    end

    known = [%{"lines" => [9, 4], "nodes" => [7, 2]}, %{"lines" => [4], "nodes" => [3]}]
    assert joined.(known) == %{"lines" => [4, 9], "nodes" => [2, 3, 7]}
    assert joined.([%{"lines" => [5]}, %{} | known]) == %{"lines" => [4, 5, 9]}
  end

  test "a query that is too long is an error" do
    assert Contracts.query(String.duplicate("a", 70_000)) == {:error, :limit_exceeded}
  end
end
