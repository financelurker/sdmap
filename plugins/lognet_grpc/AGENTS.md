<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Agent notes: LogNet plugin (`sdmap_lognet_grpc`)

Adds the gRPC services that LogNet's
[grpc-spring-boot-starter](https://github.com/LogNet/grpc-spring-boot-starter)
(`org.lognet`, Maven group `io.github.lognet`) registers to the map, as
contracts of the technology [`grpc`](../../spec/docs/technologies/grpc.md).
It builds on the `jar` analyzer and on the enrichments of the
[`grpc_java`](../grpc_java/) analyzer, and reads the application's Spring
configuration files through
[`sdmap_spring_config`](../../libs/spring_config/). Nothing in the JAR is
executed or loaded.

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
