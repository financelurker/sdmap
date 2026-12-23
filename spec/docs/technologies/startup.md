<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: CC-BY-4.0
-->

# Technology `startup`

Code that runs because its application starts, before and without any
request, such as a method that fills a cache or loads initial data.
Concept: `trigger`; contract type: `trigger`.

**Namespace:** the application that starts, by the rules of
[`sql`](sql.md): for a Java artifact its Maven `group:artifact` without
version, else the id of its source in the project's configuration.

**Address:** `start`. An application has one start, so all code that
runs at the start of one application handles the same trigger.

**Attribute:** none.

The trigger is an element of the application. Code of a module that the
application bundles handles the start of that application, since it runs
when the application does; a module that several applications bundle
handles the start of each.

Where the code that handles a start comes from:

- Spring (analyzer `spring`): the methods of beans that the container
  calls while the application starts. These are a method annotated with
  `@PostConstruct`, `afterPropertiesSet()` of an `InitializingBean`, the
  `initMethod` of a `@Bean` method, `run` of a `CommandLineRunner` or an
  `ApplicationRunner`, and `afterSingletonsInstantiated()` of a
  `SmartInitializingSingleton`. A `@Bean` method that returns one of
  these interfaces handles the start itself: it builds the object that
  the container calls, and `calls` the code of a lambda it returns.
