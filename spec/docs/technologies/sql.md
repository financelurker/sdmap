<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: CC-BY-4.0
-->

# Technology `sql`

Relational databases. Concept: `data`; contract type: `dataset`.

**Namespace:** the data source (database) that holds the table, or `null`
if it is not known.

**Address:** the table name, qualified by its schema if one is named
(`schema.table`), in lower case: SDM treats SQL identifiers as
case-insensitive, quoted or not.

**Attribute `sql`:**

| Member | Meaning |
|---|---|
| `schema_files` | The files in the artifact that create the table, sorted |
| `schema_file`, `schema`, `columns`, `primary_key`, `references` | From the first of these files: the file, the schema, the columns (each with `name` and `type`), the primary key, and the names of referenced tables |
