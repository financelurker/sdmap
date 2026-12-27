<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Agent notes: Lifecycle library (`sdmap_lifecycle`)

What the entries of a Software Documentation Map do to its stored data
(`usage` and `runs_after`). It reads only what the specification says about
code, accesses and stored fields, and knows no technology or language: what
one of them adds belongs in its analyzer.

Details are in the [README](README.md), the rules for the whole repository
in the [root `AGENTS.md`](../../AGENTS.md).

- License: AGPL-3.0-only. Every source file carries the matching SPDX
  header.
- May depend on `spec`, `sdk` and other libraries, without cycles, declared
  with `sdmap_dep/2` in `mix.exs`.
- A user-visible change adds an entry under `## [Unreleased]` in
  `CHANGELOG.md`.

- A result is never wrong. What the walk cannot follow makes it coarser or
  `possible`, with a reason. `test/random_programs_test.exs` plays random
  programs through and compares: a new kind of step belongs there, too.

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
