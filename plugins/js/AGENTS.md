<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Agent notes: JavaScript plugin (`sdmap_js_analyzer`)

Two analyzers. `js_code` (`lib/sdmap_js_analyzer/code.ex`, `code/`) reads the code of
npm projects: `Project` follows the imports, `Elements` makes elements and links. `js` is
for the JavaScript in HTML event handlers. It runs after the
[HTML analyzer](../html/), which marks the code of `on…` attributes and
`javascript:` URLs as `embedded_code` of the language `js`. The code is
parsed with [`sdmap_js`](../../libs/js/) and never run.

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
