<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Agent notes: HTML plugin (`sdmap_html_analyzer`)

Adds the user interfaces that the HTML documents and templates of an
artifact describe to the map, as the specification's [User
interfaces](../../spec/docs/data-model.md#user-interfaces) defines them. It
reads the HTML files that other analyzers report, such as `jar` and
`spring` in a JAR or `beam` in an Erlang/OTP release, through their
source, and parses them with [`sdmap_html`](../../libs/html/). HTML is
only parsed; nothing in it is executed or loaded.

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
