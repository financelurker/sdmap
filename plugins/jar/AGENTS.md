<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Agent notes: JAR plugin (`sdmap_jar`)

Reads a built Java artifact (JAR, Spring Boot JAR, WAR or EAR) and turns it
into the Java structure of the map. Of an EAR it lists the modules (`.war`,
`.jar`, `.rar` at its top level) and the JARs in `lib/` as libraries; their
code is described by their own maps (see `plugins/map_references`). Nothing
in the JAR is executed or loaded; it is only parsed.

Details are in the [README](README.md), the rules for the whole repository
in the [root `AGENTS.md`](../../AGENTS.md).

- License: AGPL-3.0-only. Every source file carries the matching SPDX
  header.
- May depend on `spec`, `sdk` and libraries, never another plugin, declared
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
