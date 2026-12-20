<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# AspectJ pointcuts (`sdmap_aspectj`)

A parser and matcher for AspectJ pointcut expressions, shared by the
Software Documentation Map plugins that read aspects: Spring AOP now,
AspectJ weaving later. `SdmapAspectJ.Pointcut` reads an expression such as
`execution(* com.shop..*Service.*(..)) && !bean(*Admin*)` and checks it
against the execution of a method: `:yes`, `:no`, `:maybe` (the outcome
depends on the run, as for `args`, `this` or `target`) or
`{:unresolved, reason}` (`cflow`, `if()`, designators that Spring AOP
does not support, unknown or cyclic named pointcuts). It never guesses.

The input is untrusted: expressions are only parsed, never executed, and
limited in length and depth.

## License

[AGPL-3.0-only](LICENSES/AGPL-3.0-only.txt)
