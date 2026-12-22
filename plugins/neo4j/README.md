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
| `reads`, `writes`, `requests` | The method that holds the call → what the Cypher uses ([`sdmap_cypher`](../../libs/cypher/)); `heuristic: true` where the code assembles the Cypher |
| Warning `unresolved_cypher` | A call whose Cypher the code does not hold, or that cannot be read; without its text |

The Cypher is what the code assembles (`SdmapJavaArchive.Addresses`):
constants stay, and a parameter of the method is looked up in its callers,
up to three levels.

## License

[AGPL-3.0-only](LICENSES/AGPL-3.0-only.txt)
