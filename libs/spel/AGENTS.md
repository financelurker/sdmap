<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Agent notes: SpEL parser (`sdmap_spel`)

A parser for the [Spring Expression
Language](https://docs.spring.io/spring-framework/reference/core/expressions.html)
(SpEL), shared by the Software Documentation Map analyzers that read Spring
code and templates: `@Value`, `@PreAuthorize`, `@Cacheable` keys,
`@ConditionalOnExpression`, Thymeleaf with Spring. It reads an expression
into a tree with byte offsets for every node, and reports what is broken as
diagnostics. It has no runtime dependencies.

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
