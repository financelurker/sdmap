<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Agent notes: Java I/O plugin (`sdmap_java_io`)

Finds the files and folders that Java code reads and writes through the JDK
and common libraries, as `dataset` contracts of the technology
[`file`](../../spec/docs/technologies/file.md). It builds on the `jar`
analyzer and reads the bytecode of the artifact's own classes; the
application's configuration files are read through
[`sdmap_spring_config`](../../libs/spring_config/). Nothing is executed. It
needs no framework, so plain Java programs are covered as well as Spring
applications.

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
