<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Agent notes: SDMap core (`sdmap_core`)

Builds the Software Documentation Map of a release from a snapshot and a
configuration, offline and deterministically.

Details are in the [README](README.md), the rules for the whole repository
in the [root `AGENTS.md`](../AGENTS.md).

- License: AGPL-3.0-only. Every source file carries the matching SPDX
  header.
- May depend on `spec`, `sdk`, `libs/reach` and `libs/lifecycle`, declared
  with `sdmap_dep/2` in `mix.exs`.
- A user-visible change adds an entry under `## [Unreleased]` in
  `CHANGELOG.md`.
- The core knows no specific source or format: anything specific to a
  technology belongs in a plugin or library.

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
