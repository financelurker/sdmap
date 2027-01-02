<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Agent notes: JavaScript and TypeScript parser (`sdmap_js`)

A parser for whole files of JavaScript and TypeScript and for pieces of
them, shared by the Software Documentation Map analyzers that read
JavaScript, such as the `js` analyzer for the code of HTML event handlers
(`onclick="return confirmDelete(this.dataset.id)"`). It reads code into a
tree with byte offsets for every node, and reports what it cannot read as a
diagnostic. It has no runtime dependencies.

`lib/sdmap_js/lexer.ex` reads one token, `cursor.ex` is the place in the
source, and `parser/` has a module for each part of the grammar. The trees
in `test/golden/` were compared with those of the TypeScript compiler; a
change to them needs that comparison again.

Details are in the [README](README.md), the rules for the whole repository
in the [root `AGENTS.md`](../../AGENTS.md).

- License: AGPL-3.0-only. Every source file carries the matching SPDX
  header.
- May depend on `spec`, `sdk` and other libraries, without cycles, declared
  with `sdmap_dep/2` in `mix.exs`.
- A user-visible change adds an entry under `## [Unreleased]` in
  `CHANGELOG.md`.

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
