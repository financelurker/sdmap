<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Changelog

All notable changes to `sdmap_java_flow` are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- `SdmapJavaFlow.Stereotypes.unresolved?/2` tells whether an annotation of a library that the map
  does not know is among others, so that it may stand for more.
- `SdmapJavaFlow.Classes.unread/1`: the types above the classes of the application that could not
  be read. Such a class may implement what a call names, so the result of the call is not
  certain. Where the class cannot be below the called type, it stays certain.
- `SdmapJavaFlow.CallPlaces.nodes/3` finds the nodes of all calls of several methods, also
  where a node names the method of a class of the source.
- A place of `SdmapJavaFlow.sites/4` has `possible` where a method on the way makes the call
  only sometimes.
- `SdmapJavaFlow.Injection.beyond/3` gives the beans in the maps that Spring injects by their
  names (`keyed`).
- `SdmapJavaFlow.Together` tells which JARs of a map may run in one JVM.
- An executor of Spring, such as a `ThreadPoolTaskExecutor`, is a bean also for a point of the
  type `Executor`, `TaskExecutor` or `AsyncTaskExecutor`.
- Objects are followed over more stops: a method reference that the method itself or a method
  that gets it calls, or that is returned as an interface of the source; the elements of a
  collection that a method of the map returns to `forEach`, or that a constructor stores.
- `SdmapJavaFlow.Generics`: the type arguments that a class gives the types above it, and
  whether a type argument fits another one.
- `SdmapJavaFlow` follows an object through a collection that the method fills and through what
  the call that gets a lambda hands it, and `returned/3` through a field, a filled list and
  `supplyAsync`. The result of a dispatched call is sure if no other method below may run.
- `SdmapJavaFlow.always?/2` and `called_before?/4`: whether a node of a method always runs, and
  whether every caller has called a method on the object that it passes.
- `SdmapJavaFlow.Choices` tells which constant in a field of the object leads to each of several
  texts (`given`), such as the table of `new Writer("orders")`.
- `SdmapJavaFlow.Undoing.returns?/2`: whether a method may still return after a node.
- `SdmapJavaFlow.EnumConstants.with_held/1` adds to the fields of an enum what each constant
  holds for good (`holds`), such as `PAID` the code 2.
- `SdmapJavaFlow.Changes` tells which calls load what a field of an object from a source
  holds, by what the analyzer says of the calls that need it (`uses`) and of the fields
  (`loads`).
- `SdmapJavaFlow.Classes.bound/4`: the class that a type parameter stands for below a
  generic class or interface. `SdmapJavaFlow.Changes` takes the object that a generic
  service gives for one of that class, not of any that the service is for.
- `SdmapJavaFlow.EnumConstants`: what the constants of an enum are created with and what
  their fields hold, moved from `Texts`.
- `SdmapJavaFlow.Texts.made_calls/2` gives the calls that a method makes, with what a
  library builds from them step by step, such as `root.get("customer").get("name")`.
- `SdmapJavaFlow.Injection`, `Conditions` and `Stereotypes`: which beans Spring puts where,
  moved from the `spring` plugin. `Injection.beyond/3` gives them for fields and parameters
  of library types, such as `Runnable`.
- `SdmapJavaFlow.Queues` and `Texts` follow queues, sinks and texts into the fields and
  parameters that they are injected into.
- `SdmapJavaFlow.Classes.super_classes/2`.
- `SdmapJavaFlow.Undoing` finds where a method runs in a transaction that its code begins
  or rolls back itself, and whether what it writes there may be lost.
- With `SdmapJavaFlow.Texts.shared/2`, processes that follow texts at the same time read
  the code of each class only once between them.
- `SdmapJavaFlow.Answers` marks where code answers a request with an error, by what
  the analyzer says of the methods that have to do with the status.
- `SdmapJavaFlow.Queues.sinks/2` finds who puts elements into a sink of Reactor, and the
  functions that work with them.
- `SdmapJavaFlow.Queues.clients/3` finds the clients that messages are fetched from,
  such as a `KafkaConsumer`, with who works with the messages.
- `SdmapJavaFlow.Queues` finds the queues over which threads hand objects to each other.
- `SdmapJavaFlow.Texts.context/7` takes what a call of a library gives, so that
  the text of a statement is followed to the call that executes it, through
  other methods, fields, branches, lambdas and method references
  (`Query::executeUpdate`). `made/1` tells which call made it,
  and a place of `placed/3` has it in its choice.
- `SdmapJavaFlow.Reaching.leaving/2` finds the objects of a method that other
  code gets, and `Texts.unexecuted/3` which of these statements no known call
  executes.
- `SdmapJavaFlow.Constraints.constraint?/2` tells whether an annotation is a
  constraint.
- `SdmapJavaFlow.Classes.content/2`: the class that a value of a generic
  type holds, through `Optional`, futures, `Mono` and the holders a caller
  names, and whether it is a sequence of them (collections, arrays, `Flux`,
  streams).
- `SdmapJavaFlow.Changes` finds where methods change the fields of objects that
  a given kind of call returned, also in the methods that they hand them to.
- `SdmapJavaFlow.Unchanged` tells whether an object is, at a node of a
  method, still the one that the method got, and which methods are getters
  that only read fields.
- `SdmapJavaFlow.Classes` tells which classes may have objects (`concrete/1`),
  which method an object of a class runs (`runs/3`), where the object of a call
  comes from (`called_on/2`) and which classes it has (`objects/5`). All were in
  `sdmap_spring`.
- `SdmapJavaFlow.Texts.put_places/3` gives a link the places that `placed/3`
  found, with `runs: possible` if none of them is sure.

### Fixed

- `SdmapJavaFlow.Stereotypes.find/3` knows what Spring Modulith's `@ApplicationModuleListener` is
  composed of. An annotation composed of others hands on to them what is set on it
  (`@AliasFor`), such as the propagation of a transaction.
- Where a method has code that never runs, the steps behind that code were taken for others:
  the objects that it passes, and the queues that it uses. The analysis of a queue could end
  there.
- An enum whose code makes an array of texts (`new String[] {"on"}`) no longer ends the analysis.
- A text from a field of a JPA entity has `{}` there (`products/{}/`) and no longer only the
  value that code stores (`products/DEFAULT/`), since the database fills the field too.

### Changed

- The methods above and below that a method overrides or runs are looked up by their signature
  (`SdmapJavaFlow.Classes.declared/3`) instead of searched among all of each class.
- `SdmapJavaFlow.Changes.find/3` asks the analyzer which methods a framework added to a class
  (`built_in`). What they set is no change of the code that calls them.
- `SdmapJavaFlow.Undoing.places/2` tells where a transaction is rolled back on every way (`:lost`).
- The methods that a call without code may run are looked up below its class. Each call looked
  through all classes, which took most of the time of `java_jdbc` on large JARs. The result is
  the same.
- `SdmapJavaFlow.Changes.find/3` looks up a method that many call once, not for each call, and
  `SdmapJavaFlow.Injection` reads the generic types of a bean once. The result is the same.
- `SdmapJavaFlow.Queues` looks at the places of a queue on several cores, and at nothing
  more where the code has no queue or sink. The result is the same.
- `SdmapJavaFlow.Constraints.index/2` takes what `SdmapJavaFlow.Types.new/1` gives, so
  that it is made once.
- `SdmapJavaFlow.CallPlaces.conditional/1` no longer has the calls of libraries that
  get a function which may not run: `jdbc.query(sql, mapper)` reads without a row, too.
- `SdmapJavaFlow.Changes.find/3` also returns the methods calling each other that it
  did not read to the end.
- `SdmapJavaFlow.Texts.put_places/3` gives `runs: possible` to a link of a method
  reference that may not run, such as `sql.ifPresent(jdbc::execute)` or
  `orders.forEach(this::store)`.
- `SdmapJavaFlow.Texts.placed/3` replaces `placed/5`. It takes many calls, each
  with its kind, and says which places may miss their call (`:unsure`): each
  method that hands the text on has to get to a call of the kind, or of kinds
  that say the same of the text, on every way.
- `SdmapJavaFlow.Constraints` gives the objects behind `@Valid` apart
  (`objects/2`), each with its own checks and the objects in it, once for all
  methods that take it. Before, each method had all checks of all objects.
- `SdmapJavaFlow.Texts.placed/3` walks only the callers that decide a text, not
  all callers of a helper for each text. The results do not change.
- `SdmapJavaFlow.Texts.placed/3` gives a place with its choice
  (`t:SdmapSdk.Link.choice/0`) where a call takes one of several texts, such as
  `paid ? a : b`, and not each of them says the fact.
- `SdmapJavaFlow.Classes.runs/3` gives only methods with code in the map, not
  one that a class inherits from a library.
- `SdmapJavaFlow.Texts` tells the constants of an enum apart:
  `Status.PAID.sql`, `status.sql()` or a constant that a caller passes gives
  the text of that constant, not that of each. Where the code leaves open
  which constant it is, each of them stays.
- `SdmapJavaFlow.Texts.placed/3` takes and gives the place of a call, its line
  and its number in the control flow, instead of the line alone.
- A place where an object comes from names the `node` of its call
  (`t:SdmapJavaFlow.site/0`); the call that `sites/4`, `given/3` and
  `handed/3` are given has its number as `at`.
- A field of `this` that a class above declares and this one hides
  (`super.orders`) is that of the class above.
- `SdmapJavaFlow.Classes.t/0` has the methods by class and key, too
  (`method_by_key`), so that `method/2` is a lookup.
  `SdmapJavaFlow.Classes.index_methods/1` gives both parts.
- `SdmapJavaFlow.Reaching.parameters/4` also returns the nodes that make
  the call, by method.
- `SdmapJavaFlow.Texts` tells the objects of a field apart by their type:
  `host.getName()` no longer gives what `wrapper.setName("jsp")` sets, if
  no class is both a `Host` and a `Wrapper`.
- `SdmapJavaFlow.Texts` follows texts through any number of callers,
  results and fields instead of five levels, and reads each once. What
  comes around a circle of calls is `{}`. The result of a call that more
  than four methods may answer is unknown: before, `value.getString()`
  gave the texts of all of them.
- `SdmapJavaFlow` follows an object or a lambda 20 callers up instead of
  five.


### Added

- `SdmapJavaFlow.Classes.lineage/2` gives the super classes of a class with
  the type arguments that each gets, and `type_arguments/1` takes a generic
  type apart. Both were in `sdmap_spring`.
- `SdmapJavaFlow.CallPlaces`: the node of a method's control flow where a
  call of its bytecode stands, looked up. Many calls in a long method no longer
  search it once each.
- `SdmapJavaFlow.elements/4`: where each object in an array or collection
  comes from that a call is given, built in place or filled with `add`.
- `SdmapJavaFlow.Constraints` finds the `isValid` methods of the
  application that check a method's parameters and result, or an object
  with `@Valid`.
- `SdmapJavaFlow.with_lambdas/1`: a context where lambdas and method
  references count as objects.
- `SdmapJavaFlow.Classes.annotations/1`, `values/2`, `string/2` and
  `method_name/1`, which were a part of `sdmap_spring`.
- `SdmapJavaFlow.Classes.inherited/2`: the methods with code that a class
  inherits.
- `SdmapJavaFlow.Reaching`: whether a method makes a call on an object that
  it is given always, possibly or never, also in lambdas and in methods
  that it hands the object to; and whether a method can end normally.

- `SdmapJavaFlow.Types`: what the code tells about each type: super types,
  sub-types, annotations with the inherited ones, and declared methods.
- `SdmapJavaFlow.Texts.once/3`: what an analyzer works out once per
  context.
- `SdmapJavaFlow.Texts.sites/3` takes a parsed method and also gives the
  references to a method that are handed the elements of a collection
  (`List.of("a", "b").forEach(jdbc::execute)`), and follows a class that
  callers pass (`load(Order.class)`).
- `SdmapJavaFlow`: an element of a collection has the type that the code
  declares for it (`List<Order>`), also where a method reference gets it
  (`orders.forEach(this::store)`).
- `SdmapJavaFlow.Classes.stored/3`: the fields that a constructor stores a
  parameter in, also through `this(…)` and `super(…)`.
- `SdmapJavaFlow.Texts`: the texts that code passes to a call, through
  branches, lambdas, results, fields, collections, interfaces and callers.
- `SdmapJavaFlow.Texts.placed/5`: what the texts of a call say, each with
  the method that decides it and the line there.
- `SdmapJavaFlow.objects/5`: the objects that a call or a method reference
  is given, of the classes that an analyzer asks for, with the types that
  the code declares where it does not create them.
- `SdmapJavaFlow`: the classes of the objects that code passes to a call or
  returns. Moved from the Spring analyzer, which used it for the events of
  `publishEvent` only, so that every analyzer of Java code can use it.
- `SdmapJavaFlow.Classes`: classes with their super types and methods.

### Fixed

- A queue or client in the field of another object (`packer.queue.add(order)`) is looked up in
  the class of that object, no longer in the class of the method.
- An object that is of one of more than ten classes stays a possible change. Before,
  such a change was missing.
- Super classes and the constructors that hand a parameter on are followed at any
  depth, not five levels.
- Calls that never run, such as those in a `catch` that nothing throws to,
  give no texts and no objects. Those behind a call that always throws do,
  as an aspect may catch its exception.
