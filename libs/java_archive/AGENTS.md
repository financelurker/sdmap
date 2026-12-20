<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Agent notes: Java archive library (`sdmap_java_archive`)

Defensive readers for Java archives, shared by the SDMap plugins that
analyze Java artifacts: the JAR plugin (`plugins/jar`) and framework plugins
built on it, such as Spring. It is a library, not a plugin: it has no
connector, analyzer or output of its own.

Details are in the [README](README.md), the rules for the whole repository
in the [root `AGENTS.md`](../../AGENTS.md).

- License: AGPL-3.0-only. Every source file carries the matching SPDX
  header.
- May depend on `spec`, `sdk` and other libraries, without cycles, declared
  with `sdmap_dep/2` in `mix.exs`.
- A user-visible change adds an entry under `## [Unreleased]` in
  `CHANGELOG.md`.
- Golden files are checked by the tests; after an intended change, update
  them with `SDMAP_UPDATE_GOLDEN=1 mix test` and review their diff.
- The test fixtures are built reproducibly by their `build.sh` scripts (JDK
  21); after changing a fixture's sources, rebuild it and check it with
  `build.sh --check`.

## Checking a change

```sh
mix format && mix compile --warnings-as-errors && mix credo --strict
mix dialyzer && mix test --warnings-as-errors
```

Projects that use this one can break too. List and check them all from
`tools/`:

```sh
mix sdmap.affected --run
```
