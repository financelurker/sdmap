<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Agent notes: AspectJ aspects (`sdmap_aspectj`)

A reader of `@Aspect` classes and their pointcuts, shared by the Software
Documentation Map plugins that read aspects: Spring AOP now, AspectJ
weaving later. `SdmapAspectJ.Advice` gives the advice methods of an aspect
with their pointcuts, and whether their code goes on to the method.
`SdmapAspectJ.Pointcut` reads an expression such as
`execution(* com.shop..*Service.*(..)) && !bean(*Admin*)` and checks it
against the execution of a method: `:yes`, `:no`, `:maybe` (the outcome
depends on the run, as `args(String)` for an `Object`), `{:maybe, reason}`
or `{:unresolved, reason}` (a part such as an unknown named pointcut
cannot be decided, and the rest limits what is selected, or not). It never
guesses. `SdmapAspectJ.TypePattern` reads the type patterns in it, such as
`@Service com.shop..*+`; the caller tells what it knows about types.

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
