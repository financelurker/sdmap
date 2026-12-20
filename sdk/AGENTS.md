<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: Apache-2.0
-->

# Agent notes: SDMap plugin SDK (`sdmap_sdk`)

Behaviours and helpers for writing Software Documentation Map plugins:
connectors, analyzers, outputs and views.

Details are in the [README](README.md), the rules for the whole repository
in the [root `AGENTS.md`](../AGENTS.md).

- License: Apache-2.0. Every source file carries the matching SPDX header.
- May depend on `spec` only, declared with `sdmap_dep/2` in `mix.exs`.
- A user-visible change adds an entry under `## [Unreleased]` in
  `CHANGELOG.md`.
- The behaviours are a public, versioned contract for plugin authors. Keep
  changes backwards compatible, or ask first.
- No Apache-2.0 project may depend on an AGPL-3.0-only one: never add
  `core`, `cli`, a library or a plugin here.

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
