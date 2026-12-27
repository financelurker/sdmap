<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# AspectJ aspects (`sdmap_aspectj`)

A reader of `@Aspect` classes and their pointcuts, shared by the Software
Documentation Map plugins that read aspects: Spring AOP and
AspectJ's weaving. `SdmapAspectJ.Advice` gives the advice methods of an aspect
with their pointcuts, and whether their code goes on to the method.
`SdmapAspectJ.Pointcut` reads an expression such as
`execution(* com.shop..*Service.*(..)) && !bean(*Admin*)` and checks it
against the execution of a method: `:yes`, `:no`, `:maybe` (the outcome
depends on the run, as `args(String)` for an `Object`), `{:maybe, reason}`
or `{:unresolved, reason}` (a part such as an unknown named pointcut
cannot be decided, and the rest limits what is selected, or not). It never
guesses. `SdmapAspectJ.TypePattern` reads the type patterns in it, such as
`@Service com.shop..*+`; the caller tells what it knows about types.

```elixir
{:ok, pointcut} = SdmapAspectJ.Pointcut.parse("within(com.shop..*) && args(String)")
prepared = SdmapAspectJ.Pointcut.prepare(pointcut, %{package: "com.shop.aspect"})
in_class = SdmapAspectJ.Pointcut.on_class(prepared, "com.shop.Orders", "orders", lookup)
SdmapAspectJ.Pointcut.match(in_class, SdmapAspectJ.Pointcut.method(method))
#=> :maybe
```

`SdmapAspectJ.LoadTime` reads `META-INF/aop.xml`, which names the aspects
that AspectJ weaves while classes load, and finds the methods that they
run round, and the calls, new objects, fields and exception handlers within
methods (`call`, `get`, `set`, `handler`).

The outcomes of `on_class/4` are those of Spring AOP. `test/fixtures/spring-pointcuts.json`
holds pointcuts with the methods for which Spring ran each of them.

The input is untrusted: expressions are only parsed, never executed, and
limited in length and depth.

## License

[AGPL-3.0-only](LICENSES/AGPL-3.0-only.txt)
