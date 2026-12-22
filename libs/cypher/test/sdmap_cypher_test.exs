# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCypherTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  doctest SdmapCypher
  doctest SdmapCypher.Lexer

  # The reads and writes of a query, as `Movie`, `ACTED_IN`.
  defp access(query) do
    {:ok, uses} = SdmapCypher.uses(query)

    all =
      Enum.map(uses.nodes, &{&1.label, &1.access}) ++
        Enum.map(uses.relationships, &{&1.type, &1.access})

    of = fn access -> for {name, list} <- all, access in list, do: name end
    {of.(:read), of.(:write)}
  end

  defp properties(query) do
    {:ok, uses} = SdmapCypher.uses(query)

    for u <- uses.nodes ++ uses.relationships,
        u.properties != [],
        into: %{},
        do: {u[:label] || u[:type], u.properties}
  end

  defp ends(query) do
    {:ok, uses} = SdmapCypher.uses(query)
    Map.new(uses.relationships, &{&1.type, &1.ends})
  end

  test "MATCH reads, CREATE and MERGE write" do
    assert access("MATCH (p:Person {name: $n})-[:ACTED_IN]->(m:Movie) RETURN m") ==
             {["Movie", "Person", "ACTED_IN"], []}

    assert access("CREATE (m:Movie {title: 'x'})") == {[], ["Movie"]}
    assert access("INSERT (m:Movie)") == {[], ["Movie"]}

    assert access(
             "MATCH (m:Movie {title: $t}) MERGE (p:Person {name: $n}) MERGE (p)-[:DIRECTED]->(m)"
           ) == {["Movie"], ["Person", "DIRECTED"]}

    assert access("optional match (a:A) merge (b:B) on create set b.x = 1 on match set b.y = 2") ==
             {["A"], ["B"]}
  end

  test "SET, REMOVE and DELETE write what their variables stand for" do
    assert access("MATCH (m:Movie), (p:Person) SET m.title = p.name, p.born = 1") ==
             {["Movie", "Person"], ["Movie", "Person"]}

    assert access("MATCH (m:Movie), (p:Person) SET m.title = coalesce(p.name, p.nick)") ==
             {["Movie", "Person"], ["Movie"]}

    assert access("MATCH (p:Person) SET p:Actor REMOVE p:Extra") ==
             {["Person"], ["Actor", "Extra"]}

    assert access("MATCH (p:Person) REMOVE p.name") == {["Person"], ["Person"]}
    assert access("MATCH (p:Person) SET p += {name: $n}") == {["Person"], ["Person"]}

    assert access("MATCH (:User)-[r:RATED]->(m:Movie) DETACH DELETE r, m") ==
             {["Movie", "User", "RATED"], ["Movie", "RATED"]}

    assert access("MATCH (m:Movie) WITH m AS movie LIMIT 1 DELETE movie") ==
             {["Movie"], ["Movie"]}
  end

  test "labels and types in all their forms" do
    assert access("MATCH (n:A:B)-[:X|Y]-(m:C|D)<-[:Z|:W*1..3]-(k:E&!F) RETURN n") ==
             {~w(A B C D E W X Y Z), []}

    assert access("MATCH (n IS A)-[r IS X]->(:(B|C)&D) RETURN n") == {~w(A B C D X), []}
    assert access("MATCH (n:`My Label`)-->()--(:B) RETURN n") == {["B", "My Label"], []}
    assert access("MATCH (n:$($label)) RETURN n") == {[], []}
    assert access("MATCH (n) WHERE n:Actor OR n:Extra RETURN n") == {["Actor", "Extra"], []}
    assert access("MATCH (n) RETURN n") == {[], []}
  end

  test "subqueries, patterns in expressions and FOREACH" do
    assert access("MATCH (a:A) WHERE EXISTS { MATCH (a)-[:X]->(:B) } RETURN a") ==
             {~w(A B X), []}

    assert access("MATCH (a:A) WHERE NOT (a)-[:X]->(:B) RETURN [(a)-[:Y]->(c:C) | c.n]") ==
             {~w(A B C X Y), []}

    assert access("UNWIND $rows AS row CALL (row) { CREATE (:A {id: row.id}) } IN TRANSACTIONS") ==
             {[], ["A"]}

    assert access("MATCH (a:A) FOREACH (x IN $l | CREATE (a)-[:X]->(:B {v: x}))") ==
             {["A"], ["B", "X"]}

    assert access("MATCH p = shortestPath((a:A)-[:X*]-(b:B)) RETURN p") == {~w(A B X), []}
    assert access("MATCH (a:A WHERE (a)--(:B)) RETURN a") == {["A", "B"], []}
  end

  test "variables end with their query" do
    assert access("MATCH (n:A) RETURN n UNION MATCH (n:B) DELETE n") == {["A", "B"], ["B"]}
    assert access("MATCH (n:A) RETURN n; MATCH (n:B) DELETE n;") == {["A", "B"], ["B"]}
  end

  test "names that look like keywords, map keys and values are none" do
    assert access("MATCH (n:Match) WHERE n.set = 1 RETURN {n: n, create: n.delete}") ==
             {["Match"], []}

    assert access("MATCH (n:A) RETURN 'CREATE (:B)' // CREATE (:C)\n /* MERGE (:D) */") ==
             {["A"], []}

    assert access("MATCH (n:A) WITH n, {n: Movie} AS x RETURN x") == {["A"], []}
  end

  test "schema commands change no data" do
    assert access("CREATE CONSTRAINT c IF NOT EXISTS FOR (m:Movie) REQUIRE m.id IS UNIQUE") ==
             {[], []}

    assert access("DROP INDEX i; CREATE (:A)") == {[], ["A"]}
  end

  test "properties of labels and types" do
    assert properties(
             "MATCH (u:User {name: $u})-[r:RATED {at: 1}]->(m:Movie) " <>
               "WHERE m.year > 1999 SET r.stars = 5, m += {seen: true, by: {x: 1}}"
           ) == %{
             "User" => ["name"],
             "RATED" => ["at", "stars"],
             "Movie" => ["by", "seen", "year"]
           }
  end

  test "ends of relationships" do
    assert ends("MATCH (a:A)-[:X]->(b:B)<-[:Y]-(c), (a)-[:Z]-(b)") ==
             %{"X" => [{"A", "B"}], "Y" => [{nil, "B"}], "Z" => []}

    assert ends("MATCH (a:A|C) MERGE (a)-[:X]->(:B)") == %{"X" => [{"A", "B"}, {"C", "B"}]}
  end

  test "procedures" do
    {:ok, uses} =
      SdmapCypher.uses(
        "CALL db.labels() YIELD label CALL { MATCH (n:A) RETURN n } CALL apoc.refactor.rename"
      )

    assert uses.procedures == ["apoc.refactor.rename", "db.labels"]
    assert [%{label: "A"}] = uses.nodes
  end

  test "refuses hostile input fast" do
    assert SdmapCypher.uses(String.duplicate("a", 65_537)) == {:error, :limit_exceeded}
    assert SdmapCypher.uses(String.duplicate("(", 10_001)) == {:error, :limit_exceeded}
    assert SdmapCypher.uses(<<"MATCH (n:", 0xFF, ")">>) == {:error, :invalid_encoding}

    for unit <- ["({", "(a WHERE ", "(:(", "[(a)--", "(:A)-[:X]->"] do
      text = String.duplicate(unit, div(10_000, String.length(unit)))
      {time, result} = :timer.tc(fn -> SdmapCypher.uses(text) end)
      assert elem(result, 0) in [:ok, :error]
      assert time < 5_000_000
    end
  end

  property "never raises, gives sorted names, and is pure" do
    part =
      member_of(
        ~w|( ) [ ] { } : - > < . , ; = + $ $x ! & % * / ' " ` \\ n m A B 1 é MATCH CREATE| ++
          ~w|MERGE SET REMOVE DELETE CALL WITH AS WHERE UNION EXISTS IS (n:A) -[r:X]-> // /*|
      )

    check all(parts <- list_of(part, max_length: 60), space <- member_of(["", " "])) do
      text = Enum.join(parts, space)
      assert {:ok, uses} = SdmapCypher.uses(text)
      assert SdmapCypher.uses(text) == {:ok, uses}
      labels = Enum.map(uses.nodes, & &1.label)
      assert labels == labels |> Enum.uniq() |> Enum.sort()
    end
  end
end
