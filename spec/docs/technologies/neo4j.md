<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: CC-BY-4.0
-->

# Technology `neo4j`

The graph database Neo4j. Concepts: `data` with contract type `dataset`
(the nodes with a label, or the relationships of a type), and `call` with
contract type `operation` (a procedure).

**Namespace:** the application that uses the database, as for
[`sql`](sql.md), so that the databases of different applications never
meet in one contract.

**Address:** case-sensitive, as Neo4j's names are, without the backticks
that quote a name in Cypher:

| Contract | Address | Example |
|---|---|---|
| Nodes with a label | the label as a node pattern (`SdmapSpec.Contract.node_address/1`) | `(:Movie)` |
| Relationships of a type | the type as a relationship pattern (`SdmapSpec.Contract.relationship_address/1`) | `[:ACTED_IN]` |
| Procedure | its name with its namespace | `gds.pageRank.stream` |

**Attributes:** a `dataset` has the attribute
[`graph`](../data-model.md#attributes-of-graph-data), which other graph
databases share. The technology has no attribute of its own.

**Reading and writing:** a Cypher query reads the labels and types that
its `MATCH` clauses name and writes those that `CREATE` and `MERGE` name.
`SET`, `REMOVE` and `DELETE` write the labels or type of the variable they
change. A pattern without label or type names no contract.
