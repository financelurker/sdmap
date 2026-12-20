<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Agent notes: SDMap command line interface (`sdmap_cli`)

The `sdmap` command line tool.

Details are in the [README](README.md), the rules for the whole repository
in the [root `AGENTS.md`](../AGENTS.md).

- License: AGPL-3.0-only. Every source file carries the matching SPDX
  header.
- May depend on `spec`, `sdk`, `core`, plugins and libraries, declared with
  `sdmap_dep/2` in `mix.exs`.
- A user-visible change adds an entry under `## [Unreleased]` in
  `CHANGELOG.md`.
- Golden files are checked by the tests; after an intended change, update
  them with `SDMAP_UPDATE_GOLDEN=1 mix test` and review their diff.
- The shell functions in `shell/` run the release in a container image; test
  them with the ExUnit tests in `test/`.
- The tests build maps from the test JARs of `plugins/jar`, so a change
  there can change goldens here.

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
