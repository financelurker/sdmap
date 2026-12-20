<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Agent notes: Thymeleaf with Spring plugin (`sdmap_thymeleaf_spring`)

A dialect of the [HTML analyzer](../html/) (`SdmapSdk.Dialect`, language
`html`) that joins Thymeleaf templates with the Spring MVC code that shows
them. It owns no attribute prefix: it reads the `th:` attributes that the
[`thymeleaf`](../thymeleaf/) dialect owns and, read-only, what the
[`spring`](../spring/) analyzer found in the controllers (`spring.views`,
`spring.model`, the `http` operations they expose). It applies only if the
map has the library `thymeleaf-spring` (Maven group `org.thymeleaf`, such as
`thymeleaf-spring6`). Expressions are parsed with
[`sdmap_spel`](../../libs/spel/), never evaluated, and nothing is guessed:
what cannot be followed is left out.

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
