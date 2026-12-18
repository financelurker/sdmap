<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Changelog

All notable changes to `sdm_sql` are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- `SdmSql.homes/2`: the applications whose databases an artifact's tables
  belong to: the applications that bundle it as a library (by Maven group,
  artifact and version), else the artifact itself.
- `SdmSql.tables/1`, moved from the `spring` plugin (`SdmSpring.Sql`).
- `SdmSql.statements/1` reads the statements of a PostgreSQL migration:
  `CREATE TABLE`, `ALTER TABLE` (`ADD`, `DROP`, `RENAME COLUMN`,
  `RENAME TO`), `DROP TABLE`, `CREATE [OR REPLACE] FUNCTION|PROCEDURE`
  with the tables their bodies read and write, and `DROP FUNCTION|PROCEDURE`.
- `SdmSql.uses/1`: the tables a statement or query (SQL or JPQL) reads and
  writes.
- `SdmSql.Schema` applies statements file by file and keeps the final
  tables and routines.
