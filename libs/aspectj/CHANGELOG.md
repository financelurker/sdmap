<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Changelog

All notable changes to `sdmap_aspectj` are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Fixed

- A `$` that starts the name of a class, as in `com.shop.$Proxy`, belongs
  to the name: `within(com.shop.*)` selects it.

### Added

- `SdmapAspectJ.Advice.declared/3`: advice that is declared elsewhere than in
  an annotation, such as in XML. `proceeds/3` also knows the `proceed()` of an
  interceptor of the AOP Alliance (`MethodInvocation`).
- `SdmapAspectJ.TypePattern.glob/1` and `glob?/2`: a name with `*` for any
  text, for other names than those in pointcuts.
- `SdmapAspectJ.LoadTime`: the aspects that `META-INF/aop.xml` names for
  AspectJ to weave while classes load, the methods they run round, and the
  places within methods.
- `SdmapAspectJ.Pointcut` reads the execution of constructors
  (`execution(com.shop.Order.new(..))`) and, with `on_code/3`, reduces a
  pointcut to what the code of a class leaves open, as AspectJ weaves it.
- `SdmapAspectJ.Pointcut.selects/1`: whether a pointcut can select the
  execution of methods, places within them, or both.
- `SdmapAspectJ.Pointcut` reads `call`, `withincode`, `get`, `set` and
  `handler`, and with `on_place/3` reduces a pointcut to what a place within
  a method leaves open.
- `SdmapAspectJ.Advice` reads aspects written in AspectJ's own language
  (`aspect`), as its compiler leaves them in the class files.
- `SdmapAspectJ.Advice`: reads the advice of `@Aspect` classes with their
  own, inherited and named pointcuts, whether its code goes on to the
  method, and the join points of methods. It was a part of `sdmap_spring`.
- `SdmapAspectJ.Pointcut.on_class/5` takes `{:proxy, declaring}` for the
  class of a proxy that stands for its object.
- `SdmapAspectJ.Pointcut.on_class/5` takes the class that declares the
  methods, for those that the class inherits.
- `SdmapAspectJ.Pointcut.returned/3`: whether advice that takes what a
  method returns runs for a method, by the declared types.

- `SdmapAspectJ.Pointcut`: a parser (`parse/1`), printer (`print/1`) and
  matcher (`prepare/2`, `on_class/4`, `match/2`) for AspectJ pointcut
  expressions as Spring AOP reads them: `execution`, `within`,
  `@annotation`, `@within`, `@target`, `bean`, `this`, `target`, `args`,
  `@args`, named pointcuts (resolved by the caller, with cycle detection),
  `&&`, `||`, `!` and their word forms. What only the run decides gives
  `:maybe`, what cannot be decided `{:maybe, reason}` or
  `{:unresolved, reason}`. Expressions are limited to 4096 bytes and 32
  levels.
- `SdmapAspectJ.TypePattern`: AspectJ type patterns with `*`, `..`, `+`,
  arrays, varargs, type arguments, annotations and their values, `!`, `&&`
  and `||`.

### Changed

- Renamed the Mix application `sdm_aspectj` to `sdmap_aspectj` and its modules from
  `SdmAspectj` to `SdmapAspectj`.
