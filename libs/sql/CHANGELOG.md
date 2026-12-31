<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Changelog

All notable changes to `sdmap_sql` are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- `SdmapSql.Query.paths/1` gives the paths of a statement of JPQL outside of its `FROM`
  clauses, and `SdmapSql.Query.sources/1` also gives what an `UPDATE` or `DELETE` changes.
- `SdmapSql.homes_by_source/2` finds the applications that bundle each of many artifacts
  without going through all libraries for each.
- `SdmapSql.Tables` finds the tables of the map that the names in SQL stand for.
  It was part of the `spring` plugin.
- `SdmapSql.Tables.matching/2` finds the tables that a name known in part may
  stand for, and `SdmapSql.Tables.unresolved/1` gives the warning
  `unresolved_sql`. It was part of the `java_io` plugin.

### Changed

- `SdmapSql.uses/1` names only tables: no longer the names that `WITH` defines,
  `dual`, or what follows `FROM` in `EXTRACT(year FROM created)`, `TRIM`,
  `SUBSTRING` and `IS DISTINCT FROM`, nor `ON DELETE CASCADE`. An alias stands
  for its table (`UPDATE o SET … FROM orders o`), and tables of `DELETE …
  USING`, `MERGE … USING`, `FROM ONLY` and `FROM (a JOIN b)` are found. An
  unknown part of a name is `{}`, wherever it is (`orders_{}`, `{}_orders`), and
  an unknown schema is left out (`{}.orders`, `{h-schema}orders`). `open` says that
  the text leaves open what it does, or to which table.
- `SdmapSql.homes/2` also finds the application that bundles an artifact
  by its content: a `library` with the artifact's `sha256`. A JAR that a
  build without Maven coordinates (such as Gradle) puts into an
  application has no group and artifact id to go by, so it was taken for
  an application of its own, and what it shares with the application that
  holds it (its database, the events of its Spring context) was kept
  apart.

### Added

- `SdmapSql.uses/1` counts `TRUNCATE [TABLE] name` as writing the table.
- `SdmapSql.homes/2`: the applications whose databases an artifact's tables
  belong to: the applications that bundle it as a library (by Maven group,
  artifact and version), else the artifact itself.
- `SdmapSql.tables/1`, moved from the `spring` plugin (`SdmapSpring.Sql`).
- `SdmapSql.statements/1` reads the statements of a PostgreSQL migration:
  `CREATE TABLE`, `ALTER TABLE` (`ADD`, `DROP`, `RENAME COLUMN`,
  `RENAME TO`), `DROP TABLE`, `CREATE [OR REPLACE] FUNCTION|PROCEDURE`
  with the tables their bodies read and write, and `DROP FUNCTION|PROCEDURE`.
- `SdmapSql.uses/1`: the tables a statement or query (SQL or JPQL) reads and
  writes.
- `SdmapSql.Query.select/1`: what the outermost `SELECT` of a query (SQL or
  JPQL) selects: the class and arguments of a constructor expression, or
  the selected values with their paths and aliases; the names of its
  `FROM` clause and its joins with their aliases. A JPQL query that
  begins with `FROM` selects its entities, without `items`.
- `SdmapSql.Query.sources/1`: the `FROM` clause and joins of every `SELECT`
  of a query, also of its sub-queries.
- `SdmapSql.Schema` applies statements file by file and keeps the final
  tables and routines.

### Changed

- Renamed the Mix application `sdm_sql` to `sdmap_sql` and its modules from
  `SdmSql` to `SdmapSql`.

### Fixed

- The events of a trigger (`CREATE TRIGGER t AFTER INSERT, DELETE ON orders`) are
  no names of tables.
- `SdmapSql.uses/1` reads the further names of a `FROM` list (`FROM a, b`)
  and HQL's `DELETE` without `FROM`, `UPDATE VERSIONED` and `JOIN FETCH`;
  `UPDATE` in `ON CONFLICT DO UPDATE`, `ON DUPLICATE KEY UPDATE`, `FOR
  UPDATE`, triggers and grants no longer counts as a written table.
