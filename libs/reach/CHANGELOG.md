<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Changelog

All notable changes to `sdmap_reach` are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- `SdmapReach.Words.unserved/3`: what every output says where no code receives a request (`no
  provider in the map`) or a message (`no listener in the map`).
- `SdmapReach.Given` knows the class of the object: a method of a base class that calls one of
  `this`, or a callback of an entity, leads only to what this class runs where the caller makes
  the object, or the entity tells its class. Before, it led to the methods of all classes below.
- `SdmapReach.Transaction` knows whether a transaction runs, none, or neither is sure:
  `settle/2` says whether a listener runs at its end, at once or never, `entered/1` in which one
  a lambda runs, `heard/2` what holds for a sender. `Words.received/1` and `arrives/1` say `or at
  once without a transaction` of a listener that does.
- `SdmapReach.Words.does/1`: what code does with data or a setting, such as `read`, for every output.
- `SdmapReach.Transaction.groups/1`: the listeners of an event, all of which get it, by when
  they run: as it is sent, in a phase of the transaction, or in a thread of their own.
- `SdmapReach.MethodRun`: how a method runs, asked in one place by every output and query: when
  and for which elements a step does (`condition/3`, `dependence/2`, `use/4`), whether again and
  again (`repeated?/2`), and its steps in the blocks of its code and beside each other
  (`arrange/3`).
- `SdmapReach.EachElement`: how often code runs that a pipeline of a method runs for what it
  goes through (`for each Order`, `if kept`, `if present`, `may stop early`, `several at
  once`). `CallTargets` no longer calls it only possible, and `Blocks.of/2` puts it in a loop.
- `SdmapReach.Words.sent/2` and `Blocks.repeated/1`: an event that is sent in a loop is
  received for each that was sent.
- `SdmapReach.Concurrent.fails_sender?/1`: whether an error of a listener reaches the sender.
- A call runs only what the key that it gives `picks`, and only the object that says that it is
  for what the call gives (`if (handler.supports(name)) handler.handle(…)`), also by the class
  of an object that the caller creates.
- `SdmapReach.Words.deeper/0`: what a step says behind which a bound leaves out what follows.
- `SdmapReach.Transaction`: where the transaction of a sender ends, and whether the listeners
  of an event have an order. `SdmapReach.offerers/2` gives listeners in the order in which
  they run, by phase and `precedence`. A reader that goes through the steps of an entry keeps
  what waits for the end of the transaction in a `t:Transaction.within/1` (`enter/2`, `under/2`,
  `wait/4`, `leave/3`).
- `Flow` and `Order` know where a method makes an object, so the constructor has its place
  and its condition.
- `SdmapReach.Concurrent` says when a step runs that nobody waits for: `waiting/3` marks the
  steps of a method, `along/2` follows them on a way through the code, and `later/1` gives
  the phases and threads on it in order, now as a list. `Effects.reached/4` says which effects
  of a method happen so, as a third part of `t:Effects.unsure/0`.
- `Order.all_places/1`: every place of each method that a control flow names.
  `Words.arrives/1` and `Words.later/1` say in words when something happens.
- `SdmapReach.Given`: what a method does for the constants that a call gives it, and
  `CallTargets.apart/3`, which puts that into the elements and links that a reader follows.
- `EveryWay.possible/1` marks what a link stands for as only possible, and `Surely.places/3`
  gives the nodes of the links of a method.
- `SdmapReach.Flow`, from `sdmap_core`: when the steps of a method run, in words.
  `MethodRun.use/4` says at which nodes a method uses a contract and when, also of what the
  framework does once the method is over (`Order.after_method/1`), which `Order` places
  behind its other steps. `Words.received/1` says when the listener of a link runs.
- `SdmapReach.EveryWay.first/2`: those of the given nodes that no other one runs before.
- `Chains.receivers/3`: the code that receives each contract that code sends to, and
  `Concurrent.later/1`: when it runs if the sender does not wait.
- `SdmapReach.Places`: sets of places in a list, in blocks with a bit for each place.
- `SdmapReach.Effects.numbered/1` gives effects that are any terms their places.
- `SdmapReach.Results` follows what methods return to their callers, to tell whether the code
  in a stream or a publisher runs. `SdmapReach.unused?/1` names the calls that do nothing,
  which no chain follows.
- `SdmapReach.undone?/1`: whether an exception undoes what a link writes.
- `Concurrent.unanswered?/2` and `Concurrent.at_once?/1` tell whether whoever sends a
  message waits for those that take it.
- `CalleesFirst.waves/2` gives groups of nodes that may be worked on at the same time.
- A chain follows the attribute `uses` of the link of an entry: of a method that it
  lists, only the contracts named (`own/3`, `named/1`, `names?/2`, `uses?/3`,
  `SdmapReach.Chains`).
- `SdmapReach.EveryWay.put_operations/3` marks the operations of a sure link that are
  only possible.
- `SdmapReach.Surely` finds which nodes of a method run whenever it ends normally and
  which only under a condition, and `CallTargets.conditional/1` has the links that code
  follows only so. `SdmapReach.Effects` tells of each effect whether it always happens, is
  conditional or only possible (`with_happens/2`).
- `SdmapReach.Skipped` finds which exceptions make a method go on past a node
  without running it.
- `SdmapReach.Saves` gives a function that stores an object once for each way that
  its calls save by it, with the operation and the events of that.
- `SdmapReach.Effects` takes `{:own, method}` in codes: a method without its callbacks.
- `SdmapReach.Errors.settle/4` finds which errors may come out of the methods that
  handlers of errors intercept.
- `SdmapReach.Returns.passes_on?/1` tells whether code that intercepts a call surely
  lets its errors through.
- `SdmapReach.unstored?/1`, `losable?/2`, `unstored/1`, `stored/1` and `called/2`,
  and the effects of a method under `{:reading, method}`: what it writes to
  relational tables in a transaction that only reads or may be rolled back (`persists`)
  is only possible.
- `SdmapReach.runs/1`: whether what a link says surely happens where its code runs.
- `SdmapReach.Effects.reached/4` says of the effects of each method which are only
  possible.
- `SdmapReach.Effects`, moved from `sdmap_webmap`: what methods cause outside the
  application, themselves and by all that they run. The reader says which
  effects a link has and what runs without a call.
- `SdmapReach.Dispatch.made/2` finds the interfaces of which a framework makes
  the object (a component represents them, such as a Spring Data repository).
  Their methods without code count like methods with code: `counts?/3`
  says so of one, and `followed_in/4` follows a call for a reader that has the
  implementations. `SdmapReach.CallTargets.counts?/2` says the same as
  `counts?/3` from the calls of a map. `one_of?/3` says whether a method is
  one of several that a call may run, the called one included.
- `SdmapReach.Interceptions` follows code that intercepts an interceptor of a
  framework to where that runs.
- `SdmapReach.deferred/1` says when a write comes that the code does not ask
  for where it stands.
- `SdmapReach.CalleesFirst`, moved from `sdmap_lifecycle`: the nodes of a graph,
  each after all that it leads to.
- `SdmapReach.EveryWay`: whether every way on which a method ends normally
  passes one of some nodes, exceptions that it catches included.
- `SdmapReach.EveryWay.put_runs/3` tells whether a link that stands for several
  places of a method is only possible. It was in `sdmap_spring`.
- `SdmapReach.CallTargets.sure/3` tells which methods a dispatched call runs
  for sure, the same for queries and the data lifecycle.
- `SdmapReach.Concurrent.goes_on?/1` and `open?/2`: whether a method goes on
  before a request is answered, and whether it ever waits for it.
- `SdmapReach.Order.runs/1` gives the place of each lambda of a flow, in one
  pass.
- `SdmapReach.Blocks` splits the control flow of a method into the nested
  blocks that a sequence diagram draws: branches, loops, `try` with its
  handlers, and where a way ends. `SdmapReach.Condition` holds under which
  decisions a step runs, and `SdmapReach.Words` puts it into words.
- `SdmapReach.Order.last_calls/1` gives the last call of each source line.
- `SdmapReach.Origins` finds the entries that set off a method, each with a
  shortest chain. `SdmapReach.Chains` has the steps it goes over: the calls
  (`SdmapReach.CallTargets.steps/4`), and from code that sends to a contract to
  the code that receives it. The calls that an entry names and the application
  that a chain is in are part of the steps, so that a search visits each
  method once.
- `SdmapReach.Interceptions` finds what sets off code that intercepts
  places, such as an aspect, a filter, an interceptor of a client or a
  callback: which calls pass a proxy, which methods use the client or
  access the data.
- `SdmapReach.Dominators` finds which nodes of a graph lie on every way to
  a node, in nearly linear time, so that whether one always runs before
  another is a lookup.
- `SdmapReach.Order.calls/1` gives the nodes that call each method, for a
  reader that asks for many methods of the same flow.
- `SdmapReach.Concurrent` tells which code of a method runs beside the rest and
  until when, and arranges the steps of a method by it (`arrange/2`);
  `repeats/3` names the starts that a loop makes several of at once.
- `SdmapReach.Order.places/1` gives the first place of each method that a
  flow names.
- A call on a bean reaches the methods of the classes that the bean's
  `represents` link names in `runs`, such as those of a repository fragment
  that is a bean itself or that several repositories share.
- `SdmapReach.Order.round_calls/2` and `apart/3`: what intercepts the calls
  of a method at the caller, and what intercepts its other steps.
  `in_order/3` places the latter by their node.
- `SdmapReach.Interceptions.nested/2`: what intercepts the code of an
  `intercepts` link, from the outside in. `find/2` and `places/2` lead from
  code that intercepts to what intercepts that.
- `SdmapReach.Returns` corrects the control flow and the links of methods
  for calls that aspects end otherwise than the called method does.

### Changed

- `SdmapReach.Blocks.code/2` reads a method once for the blocks of several lists of its
  nodes, and `SdmapReach.MethodRun.arrange/3` uses it: a method that starts many tasks takes
  work that grows with them, no longer with their square.
- `SdmapReach.Effects.reached_each/4` follows only the calls of methods that may reach an
  effect. Of what serves entries alone, `entered` has only the methods for which that may
  change what they reach, which takes work that grows with the methods, no longer with the
  entries times the methods.
- `SdmapReach.CallTargets.settled/4` finds the targets of all calls a second time only where
  calls that are gone can change them: one of a bridge method, or one that told what a
  method gets. Else it finds only those of the methods that changed. With `shared?` it uses
  all cores. The results are the same.
- `SdmapReach.Effects` takes effects as places and gives sets of them as
  `t:SdmapReach.Places.t/0` instead of sorted lists, which take less time and memory.
- `SdmapReach.Errors` leaves out an error that a `catch` on the way stops
  (`SdmapReach.Escapes`), one that needs a library where a method leads to none, and those of
  constructors and lambdas. Before, each error that some code below a method created
  counted for it, and each of a library everywhere.
- `others/2` takes the uses of a method that `uses/1` gives once for all methods, so a method
  with many uses no longer takes the square of their number.
- `unsure?/1` and `runs/1` take a link with `heuristic` as only possible, whatever its type.
- `CallTargets.settled/3` leaves out the links that code follows only under a condition;
  `CallTargets.with_conditional/2` adds them.
- `SdmapReach.Effects.reached_each/4` finds what the methods reach for several lists
  of effects in one pass over the calls, and `elsewhere/3` takes several lists.
  `SdmapReach.homes/2` looks only at code that leads to contracts of several sources.
- A call that may run no lambda is no longer compared with every step of its
  method, which grew with the square of the length of a method. The results do
  not change.
- `SdmapReach.Entries.calls/3` also gives the entries that run too much code to
  follow it.
- `SdmapReach.serving/3` is told which methods count.

### Fixed

- A call that only one class implements is possible, not certain, where a class that was not read
  may be below the called type too (`SdmapReach.Unread.below/2`).
- `SdmapReach.Words.unread?/1` tells whether some of what a map describes was not read, and
  `about_all/2` words what is said about the whole map as only possible then.
- `SdmapReach.Skipped` takes a call with `throws: false` as one that skips nothing, and
  `settled/3`, which `SdmapReach.CallTargets.settled/4` applies, leaves that out where something
  that intercepts the call may throw.
- On which object a method calls another is right also behind code that never runs.
- `SdmapReach.EachElement` says `if none` for what a chain runs only without an element, such as the
  function of `orElseGet`.
- What runs because a method failed is certain where the method always does:
  `SdmapReach.Returns.always_throws?/1`, `always_failing/4` and `after_failures/2`.
- A call through an interface of the source runs only what the code puts into the collection,
  also if another method hands it in, and a lambda decides by the constants that it gets.
- What a method does for a constant of its caller is no longer sure where it stands in a branch
  and gets a constant as well.
- Behind a `listens` link with `persists`, what the listener writes may not be stored.
- `Returns`: after an event with a synchronous listener that always throws, the sender does not go
  on, and neither does its caller. A sender that catches the error goes on in its handler.
  `Returns.after_events/2` tells the same before all links are known.
- `Errors`: an error of a synchronous listener, or of one before the commit, reaches the code
  that sent the event, and so the handlers of its callers.
- What one call reads is shown before what it writes: a removal reads the lines of an order
  before it deletes them.
- Where a generic service may call the method of several repositories, a caller has chosen
  one, and what that does stands at the caller. `SdmapReach.Dispatch.chosen/2` says so for
  every reader: before, `SdmapReach.Effects` alone followed this rule, and
  `SdmapReach.Chains` led from each table back to the entries of all others.
- `SdmapReach.Effects` counts code that runs round the method of one of these repositories.
- Finding the objects of a value takes time in line with the code, also where many
  variables follow, each made of the one before in several branches. Before, each more
  took up to 25 times as long.
- `unsure?/1` reads `runs: possible` of a `listens` link.
- `SdmapReach.Entries` follows, from a class that several sources have, the calls into
  its own source. Before, it went on in the last of them, and could fail there.
- `SdmapReach.offerers/2` also finds what offers an interaction (`offers`).
- A call of a method that several repositories share (`save` in a generic
  service) runs, for an entry, that of the repository its service holds, not
  those of all.
- What the calls of an entry run no longer goes through all classes below the
  type of a field for each entry.
- `SdmapReach.Passing` and `SdmapReach.Dispatch.reached/2` leave out the
  calls of a method that never run.
- `SdmapReach.offerers/2` gives a listener with `heuristic`, or with a
  `condition`, as possible.
- A call on a field that the class of the object hides reaches what the
  field of the class above holds (`in` of a field value).
- A call on what a container holds that the code makes in sight reaches
  only the methods of these objects (`objects` of a `create` node), and a
  method reference on a known object (`port::run`) is a call on it.
- A dispatched call on the second parameter of a lambda
  (`first.thenCombine(second, (a, b) -> b.run())`) no longer runs on what
  the first one is: a parameter is what the node of the lambda names as
  `receives`.

### Added

- `SdmapReach.Passing` also decides by the class of the object, for links
  that hold only for the objects of some classes (`scope.objects`).
  `entered/1` does so for a method that a contract enters.
- `SdmapReach.Passing`: on which object each call is made, and so whether it
  passes the code that a proxy puts round the called method.
  `SdmapReach.CallTargets.object/2` has it for every reader of a map.
- `SdmapReach.Order.behind/1`: what a method calls behind the last place
  where it goes on to what it intercepts.
- `SdmapReach.Order.place/2` and `proceeds/1`: where a node runs, and where
  a method goes on to what it intercepts. `in_order/3` places a node among
  the steps, and no other step at it.
- `SdmapReach.CallTargets` holds what the dispatched calls of a map run,
  found once for every reader. It has keys and ids instead of elements, so
  that it stays small when it is stored or copied. `methods/2` gives the
  methods that each call reaches.
- `SdmapReach.Entries.calls/3` gives the links of entries the attribute
  `calls`: what the methods behind the entry call on the objects that this
  code makes, hands over and stores in fields, or that the `beans` of the
  entry name.
- `SdmapReach.Entries.by_method/3` and `behind/3` give the calls behind a
  method that runs for entries alone, for readers that show methods.
- A dispatched call on an object from a static field, from a field of
  another object of a known class, from a collection in a field (`objects`
  of a field), or that a called method only hands back
  (`requirePort(new PortA())`) runs the method of the class of that object.
- A dispatched call on an object of a known class that the method does not
  create itself (`class` of a value in `objects`) runs the method of that
  class.
- `SdmapReach.Order` places a lambda at the node it names as `runs`.
- `SdmapReach.Order`: where a step of a method stands in its code, as the
  specification's "The order within a method" says (`in_order/3`,
  `calls_to/2`), for every reader that lists what a method does. It was
  in the core (`SdmapCore.Query.Flow`), which libraries cannot use.
- `SdmapReach.serving/2` gives the steps of code that serve the entry of a
  chain; `t:home/0` holds the calls behind it, and `application/1` its application.

- `SdmapReach.Dispatch` narrows a call on a parameter of a private method
  to what all its callers pass, one on a field that a constructor fills
  (`new Logged(new PortA())`) to what the code creates the object with, and
  one on an element of `List.of(…)`, `Set.of(…)` or `Optional.of(…)`
  (`objects` of a call) to what these are given, where the map shows all such places.
- `SdmapReach.Dispatch` narrows a call on an object that the code makes in
  sight to its class: `Port port = new PortA(); port.run()`, also through a
  branch, a method that returns the object (a factory), or a private or
  final field without annotations. Before, such a call reached every class
  that implements the interface.
- `SdmapReach.homes/2`, `home/2`, `behind/4`, `own/3` and `others/2`:
  rule 9 of the specification's "Following a chain" for the readers that
  follow one. An artifact that several applications contain has a link
  to the contract of each where it uses what each has for itself;
  `homes/2` gives these applications, `home/2` and `behind/4` the one a
  chain is in at its start and behind a contract, `own/3` the steps of
  code that a chain in an application follows, and `others/2` the
  applications a chain backwards is not in.
- `SdmapReach.Dispatch.certain/2`: the methods that the calls on `this`
  of a method reach for sure, where each `exposes`, `listens` and
  `handles` link of the method names the `beans` it is called on and no
  call of the map leads to it. The method then runs once for each bean,
  and a call on `this` runs the method of each of their classes.
- `SdmapReach.Dispatch` lets a bean that represents several classes run
  the methods of each of them: where a call may be made on one of them
  (a bean of the injection point, the receiver or a class below it), the
  others count too. A call on the bean of a Spring Data repository so
  reaches the code of its fragments, which do not implement the
  repository interface.
- `SdmapReach.Dispatch` follows two more objects: a reference to a method
  of the object it is called on (`Port::run`) runs on what the call that
  gets the reference is made on, and a parameter of a lambda's body is a
  value that the lambda captures or what the call that gets the lambda is
  made on.
- `SdmapReach.Dispatch`, moved from `sdmap_uml` (`SdmapUml.Dispatch`, and
  `implementations/2` from `SdmapUml.Sequence`) so that the query follows
  a dispatched call to the same methods as the outputs that draw the
  code: `index/3`, `targets/5`, `variants/1`, `class_name/2` and
  `implementations/2` as before.
- `SdmapReach.Dispatch.reached/2`: for each dispatched call of a method,
  the methods that the places making it reach together; and
  `followed/4`: the methods to follow for a `calls` link, given that.

- `stub_address/3`: the gRPC method that a call of a stub method makes,
  used by `SdmapUml.Requests` and the core's abstract chain alike.
- `SdmapReach`, moved from the core (`SdmapCore.Query.Reach`) so that outputs
  follow a call to its handler by the same rules as the query: `from/2`,
  `to/2`, `ends?/2` and `contract_id/1` as before, `offerers/2` for the
  code that offers a contract, and `access/2` for a map given as lists.

### Changed

- `SdmapReach.Dispatch.followed/4` takes a function for the overriding methods
  and asks it only for a dispatched call.
- What the calls of a map run is found in one pass over its code, for a large
  application in about a ninth of the time. `SdmapReach.CallTargets.settled/3` finds it together
  with where aspects let callers go on, a second time only if that changes it.
  `SdmapReach.Entries.calls/3` and `SdmapReach.Returns.settle/4` take what it
  has. `SdmapReach.Passing.find/2` leaves out calls of methods without a proxy
  round them, where the object decides nothing. The maps are the same.
- A `publishes` or other use with `nodes` stands at the first of them
  (`SdmapReach.Order.in_order/3`) and goes with them (`SdmapReach.Returns`),
  whatever else its line holds.
- `SdmapReach.Dispatch.index/3` finds the targets of each dispatched call,
  once for all calls that ask the same. The time for `targets/5`,
  `reached/2` and `variants/1` no longer grows with callers times
  implementations. The results are the same.
- A call on a private or final field that the code sets from itself
  (`state = state.next()`) runs only for the classes that get there, not
  for each class of its type.
- Plain values are recognized by the marks of the control flow, no longer by
  the names of Java types. A map of an earlier version may show more
  possible targets of a call until it is built again.
- `SdmapReach.stub_address/3` finds the stubs of any technology and returns
  the technology with the address (`{"grpc", "shop.v1.Pricing/GetQuote"}`).
- `SdmapReach.Dispatch` tells the body of a lambda by its `access`
  (`synthetic`), no longer by its name in Java.
- Renamed the Mix application `sdm_reach` to `sdmap_reach` and its modules from
  `SdmReach` to `SdmapReach`.
