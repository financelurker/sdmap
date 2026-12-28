<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# SQL reader (`sdmap_sql`)

A tolerant reader of SQL schema files and migrations, shared by the
Software Documentation Map plugins `spring` (`schema.sql`) and `flyway`
(migrations). It finds tables with their columns, primary keys and
references, and stored functions and procedures with the tables their
bodies read and write, and the tables a query reads and writes
(`INSERT`, `UPDATE`, `DELETE`, `MERGE` and `TRUNCATE` write).
`SdmapSql.Tables` finds the tables of the map that these names stand for. It
never executes SQL.

The input is untrusted: the reader never raises, and a statement it does
not understand is skipped.

## License

[AGPL-3.0-only](LICENSES/AGPL-3.0-only.txt)
