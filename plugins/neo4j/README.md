<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Neo4j plugin (`sdmap_neo4j`)

Finds what Java code does with the graph database Neo4j, as contracts of
the technology [`neo4j`](../../spec/docs/technologies/neo4j.md). It builds
on the `jar` analyzer and reads the bytecode of the artifact's own classes.
Nothing is executed. Spring Data Neo4j is read by the
[`spring`](../spring/) plugin.

| Plugin | Type | Does |
|---|---|---|
| `SdmapNeo4j.Analyzer` | analyzer `neo4j` (requires `jar`) | Links methods to the nodes, relationships and procedures that their Cypher uses |

It applies to an artifact with a method that passes Cypher to the Neo4j
Java driver (`org.neo4j.driver`, also its version 1 `org.neo4j.driver.v1`):
`run` and `runAsync` of a session or transaction, blocking, asynchronous or
reactive, `Driver.executableQuery`, and `new Query(…)`.

| Element or link | From |
|---|---|
| `dataset` (technology `neo4j`) | Each label and relationship type that the Cypher names, with the attribute `graph`: the properties and, for relationships, the ends that it names. If another analyzer found it too, SDMap joins what both know |
| `operation` (technology `neo4j`) | Each procedure that the Cypher calls |
| `maps` | A class of Neo4j-OGM → the nodes and relationships that its objects are stored as, with its fields |
| `reads`, `writes`, `requests` | The method that holds the call → what the Cypher uses ([`sdmap_cypher`](../../libs/cypher/)); `heuristic: true` where the code assembles the Cypher, `runs: possible` where the method hands it on to code that may not run it, or through an interface (this analyzer does not know the beans that Spring injects) |
| Warning `unresolved_cypher` | A call whose Cypher the code does not hold, or that cannot be read; without its text |

The Cypher is what the code assembles (`SdmapJavaArchive.Addresses`):
constants stay, and what other methods, fields, branches or collections
give is followed through the code (`SdmapJavaFlow.Texts`).

## Neo4j-OGM

It also applies to code that uses [Neo4j-OGM](https://neo4j.com/docs/ogm-manual/current/):

- `@NodeEntity` and `@RelationshipEntity` classes, and classes below a
  `@NodeEntity`, with the labels, relationship types and properties that
  Neo4j-OGM gives them (`SdmapNeo4j.Ogm`).
- `load`, `loadAll`, `save`, `delete`, `deleteAll`, `count` and
  `countEntitiesOfType` of a `Session`. Loading reads the entity and what is
  one relationship away, saving writes all that its relationships reach,
  unless the code passes another depth; what is reached has the path in
  `via`. Deleting also deletes the entity's own relationships. The class of
  a saved or deleted object is its declared one (`heuristic: true`), except
  for one just created.
- `query`, `queryForObject` and `queryDto`, by their Cypher.

If the code does not show the class, as for a collection of objects, a
warning `unresolved_entity` says so. `purgeDatabase` names no contract.
A saved relationship has the type that Neo4j-OGM takes from the field that
holds it, even if the `@RelationshipEntity` names another one.

## License

[AGPL-3.0-only](LICENSES/AGPL-3.0-only.txt)
