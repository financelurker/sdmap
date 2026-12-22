<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Cypher reader (`sdmap_cypher`)

A tolerant reader of [Cypher](https://neo4j.com/docs/cypher-manual/current/),
the query language of Neo4j, for the Software Documentation Map analyzers
of graph databases, with the elements that these make of what it finds
(`SdmapCypher.Contracts`: a `dataset` for each label and relationship type,
an `operation` for each procedure, technology
[`neo4j`](../../spec/docs/technologies/neo4j.md)) and the graph that the
classes of an object-graph mapper describe (`SdmapCypher.Model`).

It **only reads**. A query is never sent anywhere or executed.

```elixir
{:ok, uses} =
  SdmapCypher.uses("MATCH (m:Movie {title: $t}) MERGE (u:User)-[r:RATED]->(m) SET r.stars = 5")

uses.nodes
#=> [%{label: "Movie", access: [:read], properties: ["title"]},
#    %{label: "User", access: [:write], properties: []}]
uses.relationships
#=> [%{type: "RATED", access: [:write], properties: ["stars"], ends: [{"User", "Movie"}]}]
```

## What it reads

- `MATCH` and patterns in expressions read; `CREATE`, `MERGE` and `INSERT`
  write; `SET`, `REMOVE` and `DELETE` write what the variable they change
  stands for, also under another name (`WITH m AS movie`).
- Labels and types in patterns (`:A:B`, `:A|B`, `:A&B`, `IS A`; a negated
  `!A` is left out) and in predicates (`WHERE n:Actor`).
- Properties in patterns (`{title: $t}`), accesses (`m.title`) and `SET`.
- `CALL` of procedures, and what subqueries (`CALL { … }`, `EXISTS { … }`)
  and `FOREACH` do. `UNION` and `;` separate the variables of queries.
- The ends of a directed relationship, `nil` where the query names no label.

Left out: commands that change the schema (`CREATE INDEX`, `DROP
CONSTRAINT`), labels computed at run time (`:$($label)`), and queries in
strings, such as those passed to `apoc.cypher.run`.

## Untrusted input

The reader never raises on its input: what it does not understand, it
skips. It is pure, so the same query gives the same result on any machine.
A query over 64 KiB or 10,000 tokens is refused with `:limit_exceeded`, one
that is no valid UTF-8 with `:invalid_encoding`. The result holds names
only, never a value from the query, which may be a secret.
