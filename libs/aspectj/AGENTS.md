<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Agent notes: AspectJ pointcuts (`sdmap_aspectj`)

A parser and matcher for AspectJ pointcut expressions, shared by the
Software Documentation Map plugins that read aspects: Spring AOP now,
AspectJ weaving later. `SdmapAspectJ.Pointcut` reads an expression such as
`execution(* com.shop..*Service.*(..)) && !bean(*Admin*)` and checks it
against the execution of a method: `:yes`, `:no`, `:maybe` (the outcome
depends on the run, as for `args`, `this` or `target`) or `{:unresolved,
reason}` (`cflow`, `if()`, designators that Spring AOP does not support,
unknown or cyclic named pointcuts). It never guesses.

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
