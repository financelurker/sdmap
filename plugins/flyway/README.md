<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Flyway plugin (`sdmap_flyway`)

Adds the database schema that a Java application's
[Flyway](https://documentation.red-gate.com/flyway) migrations create to
the map. It builds on the `jar` analyzer and reads the migrations inside
the JAR through [`sdmap_java_archive`](../../libs/java_archive/) and
[`sdmap_sql`](../../libs/sql/). SQL is only parsed, never executed.

| Plugin | Type | Does |
|---|---|---|
| `SdmapFlyway.Analyzer` | analyzer `flyway` (requires `jar`) | Applies the SQL migrations in Flyway's order and records the tables and stored routines that exist after the last one |

It applies to an artifact that bundles Flyway (a library of the Maven
group `org.flywaydb`, or a file named `flyway-*.jar`).

What it finds:

| Element or link | From |
|---|---|
| `dataset` (technology `sql`), one per table | `CREATE TABLE`, changed by `ALTER TABLE` (`ADD`/`DROP`/`RENAME COLUMN`, `RENAME TO`) and removed by `DROP TABLE`; the final columns, primary key and references; attribute `flyway` with the `migrations` that created and changed it |
| `db_routine`, `operation` (technology `sql`, concept `call`), `exposes` | `CREATE [OR REPLACE] FUNCTION` and `PROCEDURE`, removed by `DROP`; one per name, overloads included |
| `reads`, `writes` | From a routine to the tables its body reads (`FROM`, `JOIN`) and writes (`INSERT INTO`, `UPDATE`, `DELETE FROM`, `MERGE INTO`), if they are known |

Migrations are the files `V<version>__<description>.sql`, applied by
version compared as numbers (`V10` after `V2`, `V1.10` after `V1.9`), then
`R__<description>.sql` by description. Other files are ignored. The
dialect is PostgreSQL; statements the reader does not understand are
skipped.

The namespace of the tables and routines is the application: its Maven
`group:artifact` without version (such as `io.sdmap:shop-app`), else the
id of the JAR source in the configuration. So the databases of two services never
meet in one contract, even if both have a table `orders`; the same holds
for the `spring` analyzer's `schema.sql` tables.

## Options

The analyzer starts on its own after `jar`. To set its options or to keep
it from running:

```json
{"analyzers": [{"type": "flyway", "options": {"locations": ["db/migration", "db/vendor"]}}]}
```

| Option | Default | Meaning |
|---|---|---|
| `locations` | `["db/migration"]` | Folders below the classpath root that hold migrations, with their subfolders; `classpath:` is allowed |
| `max_entries`, `max_entry_size`, `max_total_size`, `max_ratio` | see `SdmapJavaArchive.Zip` | Limits for reading the JAR |

## License

[AGPL-3.0-only](LICENSES/AGPL-3.0-only.txt)
