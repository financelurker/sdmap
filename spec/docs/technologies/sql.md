<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: CC-BY-4.0
-->

# Technology `sql`

Relational databases. Concepts: `data` with contract type `dataset` (a
table), and `call` with contract type `operation` (a stored function or
procedure).

**Namespace:** the application that uses the database, so that the
databases of different applications never meet in one contract: for a
Java artifact its Maven `group:artifact` without version (such as
`io.sdmap:shop-app`), else the id of its source in the project's
configuration. A
later view of the runtime environment can show that two applications
share one database.

**Address:** the name of the table or routine, qualified by its schema if
one is named (`schema.table`), in lower case: SDMap treats SQL identifiers
as case-insensitive, quoted or not. Overloaded routines of the same name
are one operation.

**Attribute `sql`:**

| Member | Meaning |
|---|---|
| `schema_files` | The files in the artifact that create the table, sorted |
| `schema_file`, `schema`, `columns`, `primary_key`, `references` | From the first of these files: the file, the schema, the columns (each with `name` and `type`), the primary key, and the names of referenced tables |

On an `operation`, the attribute `sql` has `routine` (`function` or
`procedure`) and `schema`.
