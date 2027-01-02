<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Changelog

All notable changes to `sdmap_core` are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- `SdmapCore.Query.unserved/3`: those of some contracts that no code of the map receives.
- A build warns with `classes_not_followed` about each method that runs other code for more
  than 64 classes of its object: it may show calls and data of other classes.
- A `calls` link takes the `transaction` that another analyzer adds to it, as it takes `persists`.
- `SdmapCore.Query.chain/4` without abstractions says when the code takes each step (`condition`), and
  whether again and again (`repeated`).
- `chain/4`, `impact/4` and the way of `query path` say `for each Order` of what a pipeline
  (`orders.stream().filter(…).forEach(…)`, an `Optional`) runs, with `if kept`, `may stop
  early` or `if present`. It was `(possible)` or had no condition.
- `chain/4` marks a step behind which `depth` leaves out others (`cut`), and shows them where a
  shorter way leads there. `depth` and `limit` take `:all`.
- `impact/4` says of each entry when its receiver runs, seen from the sender (`received`), and
  `SdmapCore.Query.Impact.back/1` joins what triggers it in other maps.
- The cache keeps parts of what the analyzers find (`keep` of the input of an analyzer), in
  `part-<key>.bin`: after a change to one of several applications, an analyzer takes what
  the others gave from there. A build removes the parts that it did not use.
- `chain/4` and `impact/4` say of an event whether its listeners have an order (`any_order`),
  and give them in the order in which they run. What a constructor does stands where the
  object is made, with its condition.
- The cache keeps what an output with `render_after/3` gives for its next rendering, in
  `output-<id>.state`. An output that fails with it is rendered without.
- `impact/4`, `path/5` and `chain/4` say of each effect when it happens (`later`): in another
  thread that the code starts and does not wait for, in a phase of a transaction, or both.
  What lies behind it has that too, across contracts, and so has each entry that sets
  something off. An effect that is reached at once as surely counts as at once. `later` is
  a list. The query index has a new format, so it is written again.
- `SdmapCore.Query.Impact.across/1`: what follows in other maps is only as sure, and as late,
  as the way there.
- `chain/4` and `impact/4` place what the framework sends once a method is over (`phase`)
  behind its other steps, and tell when it does instead of an unknown condition.
- `impact/4`, `path/5` and `chain/4` follow the attribute `uses` of the link of an entry.
- `impact/4`, `path/5` and `chain/4` say of a write that it is only possible if the
  code makes it in a transaction that only reads or may be rolled back (`persists`).
- What analyzers report about the application stands in the map at the element that
  it is about (`diagnostics`), such as a method whose file access has a path that
  only the running code knows. `impact/4` and `path/5` give the elements on the way
  that have some (`gaps`), `Query.gaps/3` those behind an element, and
  `Query.gaps_around/3` those that concern one. A text that may hold a secret is
  left out. Before, only the run printed such warnings.
- `SdmapCore.Across.back/1`: for each contract a map offers, the contracts
  of other maps that meet it; `across.bin` keeps it beside the pairs
  (format 2, so it is written again).
- `SdmapCore.Query.Maps.pick/2` takes options `from` and `to`: the maps
  in which the two elements of `path` are looked for.
- `SdmapCore.Across`: the contracts that meet across maps, from the
  contracts of each map that the query index now keeps (`contracts.bin`,
  format 14, so stores are written again), for certain or possibly, near
  linear in the contracts of all maps.
- `SdmapCore.Query.Maps.follow/5` follows an answer such as that of
  `impact` or `chain` into the maps that meet its contracts, each element
  once and at most 16 maps one after the other; `route/4` finds the way
  from an element of one map into another.
- The configuration's `services` go into the map, and `SdmapCore.Config`
  has them.

### Changed

- `SdmapCore.build/3` and `build_map/3` no longer take `cache: false`. Without the folder of the
  cache, they analyze again and render every output.
- `SdmapCore.Query.impact/4` lists what the code makes right behind several contracts alike only
  behind the first of them, and names the others in `same`.
- `SdmapCore.Query.chain/4` without abstractions shows the stored data that code reads, and takes
  the option `shown`: what a view shows of an element. The chain follows the whole map, and what
  hidden code does stands where the shown code runs it (`hidden`, `through`).
- `chain/4` with abstractions takes less time where calls that may run one of several
  methods lead to much code: it reads each method once, not again for each way on from it.
- A build works out the lifecycle of data and the errors of methods at the same time. The
  query index of a view takes the elements that it shows as they are from that of the whole
  map, without encoding them again.
- A build finds the methods that each call reaches in less time: once instead of twice where
  the second time changes nothing, and on all cores.
- An element, a link or an enrichment of an analyzer that breaks the specification is left out
  alone, with the error `invalid_contribution` that names the analyzer, the place and the rule,
  also in the map at the element beside it. The rest of the map is built. Before, it stopped the
  whole build, or cost everything that the analyzer had found.
- `chain/4`, `impact/4` and `path/5` leave out what a method does not do for the constants that a
  call gives it, such as the `else` of `finish(id, true)` or the table of another
  `new Writer("audit")`. What is left is no longer conditional or possible because of them.
- A build checks the ids of the elements that an analyzer finds on several cores.
- Queries do not follow a call that does nothing since nobody uses its result (`unused`).
- Abstract diagrams mark a step that the analyzer is not sure of as possible.
- A build needs less memory while it writes: it no longer keeps the elements and links of
  the map a second time, and the query index lets go of its rows as it writes them. The
  files stay the same.
- A build gives analyzers the function `apart`: it runs a step in a process of its
  own and shares the result between processes without a copy.
- A build asks the analyzers at the same time whether they apply, not one after another.
- A build works on the map of a large application on several cores at once: it finds
  what entries do to stored data, checks the map and packs it for the cache, which gets
  it only after the check. This takes between a quarter and half less time.
- `query chain` gives a link that happens with some of the texts of a call the
  condition of the call that makes them (`made_at`), such as `if on`, instead of
  `with some of its texts`.
- A build writes only the files of an output that changed, several at a time, and
  deletes those that the output no longer has. The others keep their time stamp.
- A build writes the outputs of a large application sooner: the query index,
  which is done long before them, gives way to them.
- `chain`, `impact` and `path` follow an interceptor that a framework provides to
  the code that intercepts it.
- A table whose name another table of the map has too is named with its
  schema, such as `archive.invoice`, in every output.
- `SdmapCore.Query.Maps.pick/1` names every map when several know one of
  the two elements of a question in different maps, instead of taking the
  first.
- A build no longer keeps a second copy of the map while it writes the outputs.

### Fixed

- A call of an interface with one implementation is shown as possible where a class that could not
  be read may implement it too.
- The results of `SdmapCore.Query.impact/4` and, in a view with abstractions, the steps of
  `chain/4` say with `unread` that some of what the map describes was not read, so that what
  takes a request or message on may be there. `SdmapCore.Across` keeps the maps that this holds for.
- Code after a call that can throw nothing, in the same `try`, is no longer shown as conditional
  (`unless … is thrown`): the analysis says which calls throw nothing (`throws: false`), except where
  something that intercepts the called method, such as the commit of a transaction, may throw.
- A chain and what an entry sets off say `if none` for what runs only if an `Optional` has no value,
  and no longer that this follows what runs only for its value.
- What is sent because a method failed has no condition where the method always fails.
- The queries follow `persists` on `listens`: what the listener writes may not be stored.
- `impact/4`, `path/5` and `chain/4` no longer go on from a generic service to the tables
  of every repository that it may hold, nor back from a table to the entries of all others:
  the caller has chosen one, whose tables stand at the caller. The method of the service
  itself still names them all as possible.
- `impact/4` says of what intercepts an asynchronous listener that it runs
  `asynchronous`, as the listener does.
- `impact/4` says of an effect that the code makes on some of its ways only that it is
  `conditional`. Before, it read as if it always happened.
- `chain/4` and `path/5` say of a step in a `try` that it does not run if a call
  before it throws an exception that the code catches and goes on after (`unless … is
  thrown`, items of kind `:unless`). It counted as one that always runs.
- A build no longer fails (`BadMapError`) if several sources have the same class, such as
  two services with the same generated gRPC classes. The calls behind an entry are those
  of its own source.
- Where each way of a decision writes the same (`if (paid) save(order); else
  save(draft);`), `chain`, `path` and diagrams say when the decision runs, such as
  `always`. Before, they said that the condition of the first way must hold.
- The map says in `errors` which errors may come out of a method that handlers of
  errors intercept, and all queries leave out the handlers of the others.
- Queries follow a call that only creates an entity, or only updates one, to the
  callbacks of that. The map says so in `saves` of the call.
- `query chain` says of code that only a pattern joins with a request or message
  that it is only possible, as `query impact` does: `GET /shops/all` may go to
  `GET /shops/{name}` of another service.
- `query impact` says "possible" of an effect that is sure only behind a message but
  not where the answer lists it.
- `impact` names what carries or presents a class however many classes copy or
  derive from it. Before, it stopped after 1,000.
- `query chain` and the diagrams no longer say that only intercepting code
  decides whether a call runs: a lambda may also not run because the called
  code has nothing to run it for (`if intercepting or called code lets it run`).
- A chain, a path and `aspects` say of code that intercepts a place that its
  order is not known, or that only one of several runs
  (`SdmapCore.Query.Aspects.among/1`). Before, they showed it in the order of the
  element ids, as if that were known.
- Queries say of a possible `requests`, `publishes` or `reads_resource` that
  intercepting or called code lets it run, as they do of a read or write.
- `impact` and `chain` say of what a call does with only one of its texts
  (`choices` of a link) that it does so `with some of its texts`. Before, they
  said that each call does all of it.
- `chain` with `abstract` gives what one of several methods does that a call
  may run the condition `if the call goes to OrderPort`, where the map does
  not know which of them runs. What several of them lead to names them all, and
  what each of them does has no such condition, or `(condition unknown)` where
  one of them decides it. Before, the chain said that all of them run,
  `always`, while `impact` said `possible`.
- `chain`, `impact` and `path` follow a generic service only to the
  repository that the service of the entry holds. Before, the repositories of
  all services came with it, so that a table was written by entries that never
  do so.
- A called method with code is only possible if the call may as well run one that
  overrides it. Before, `impact` said that it always runs.
- Callbacks of a read or write that is only possible, and what they write
  (`REVINFO`), are possible as well. Before, `impact` said that they always run.
- A chain in a view with abstractions follows all code. Before, it stopped after
  400 methods for each step and did not say so: what the others use was
  missing. It reads only the code that leads to a contract, so that it is
  not slower.
- A chain says of data that code reads or writes only on some of its ways, where the
  map shows that code only at its caller (`runs: possible`), that it does so
  `if intercepting or called code lets it run`.
- A chain and the sequence diagrams say `if it is stored` of a write that the end of
  a transaction may leave out. Before, they named intercepting or called code.

### Added

- A build warns with `entry_not_followed` about each entry that runs too much
  code to follow its objects: it may show calls and data of other entries.
- `SdmapCore.Query.Maps.pick/1` decides which of several maps answers a
  question about one element: the one map that has it, or why none does
  (in several maps, in none, or the two elements of a path in two maps).
- `SdmapCore.Query.impact/4` gives `lifecycle`: what the entries do to a
  dataset, or what an entry runs after.
- A build says on each dataset which entries of the application create, read,
  update or delete its records, from which value to which they take a field
  such as a status, and which value they need before (`usage` and
  `runs_after` in the map).
- `SdmapCore.Config` takes the locations of a project from the function that
  `:sdmap_core, :locations` names: its folder, and where the snapshot, the
  map cache, outputs without a path and the files of the server go. The
  snapshot and the paths of outputs may then be left out.
- An output is told whether the map is shared between processes (`shared` of
  `SdmapSdk.Output.Input`).
- A step of `chain` with abstractions has `while`: the earlier uses that may
  still run, since the method started them in parallel. `then` names no
  such use any more. `path` gives the methods on the way to it, each with
  the places where it goes on, and `parallel` whether it runs in parallel.

### Changed

- `impact/4` takes about a seventh of the time where code leads through several
  channels, one after the other, and grows with their number instead of its square.
  It names the methods of an effect (`via`) with the fewest contracts between first.
  The query index is written again (format 16).
- `SdmapCore.Query.impact/4` names of several writes to a table one that does not
  only come at the end of the transaction, if there is one.
- What follows the last analyzer of a build works out only once what the calls
  of the map run. The map stays the same.
- A build keeps the map sorted while analyzers add to it (`SdmapCore.Found`),
  instead of sorting it again after each of them, and reads what they found
  without copies, also with a single source. It takes less time, for a large
  application about a tenth after the last analyzer. The progress event
  `{:map, :started}` comes when the last analyzer is done, so that no analyzer
  seems to take the time that the whole map needs.
- What code reaches through an interface with one implementation is
  `possible` in a query where the map does not know the object, such as one
  that a setter or a `ServiceLoader` gives. It was sure.
- `query impact`, `query chain` and `query path` take a request with
  `synchronous: false` as one that runs beside the method until a node waits
  for it: `impact` calls it and what serves it `asynchronous`.
- `query chain` says for an object that a library gets that the library may
  call it (`if what gets the object calls it`), as `impact` does.
- `query impact` and `query path` are faster: the index of the whole map has
  the steps of all chains, forwards and backwards, as numbers, and `path`
  builds only what leads to the target or comes before it. `path` also finds
  ways that the bound of its tree cut off before. `SdmapCore.Query.path/5`
  tells how many links one takes at least (`least`) if `depth` is too small,
  and `impact/4` takes a `limit` and gives `upstream` as a page (`items` and
  `total`).
- `after` of `query chain` names no plain getter or setter any more, such as
  `event.item()`: they do nothing that a use could come after.
- `SdmapCore.MapServer` is now `SdmapCore.Server`; its diagnostic is
  `[server]`.
- `query impact`, `query chain` and `query path` show an event behind what
  runs before it on the same line, such as the write of a publisher of the
  application's own (`outbox.publish(new Shipped(id()))`).
- A build checks the map against its schema and rules in about a sixth of the
  time, which was most of "Built map". The map and the errors stay the same.
- The query index takes less than half of the space: a view refers to the
  rows that it shares with the whole map, and the links of an element are
  stored once. A build writes it in about half of the time on several cores.
  The answers stay the same. The index has a new format, so the first build
  writes it again.
- A build after reading unchanged sources again writes only the files of an
  output that name the new snapshot, if the output implements
  `update_sources/3`. The outputs are the same as before.
- `query chain` in a view with abstractions takes far less time for long
  methods: its time grows with the steps of the methods instead of with
  their cube. It reads the control flow and the steps of each method once per
  question. The answers stay the same.
- `SdmapCore.Query.Flow.read/1` reads a control flow once for `calls_to/2`,
  `calls_at/2`, `condition/2` and `before?/3`, which take what it gives
  instead of the control flow, as `dependence/2` and `decision/2` take
  that of `analyze/1`.
- Where two analyzers find the same link and only one is sure of it, the
  map has the sure one.
- Queries follow an aspect on an inherited method only for the objects it
  holds for, and mark it as possible where the class of the object is not
  known. The map cache and the query index have new formats, so the first
  build analyzes the snapshot again.
- The `matches` links between contracts are found through a prefix tree of
  their addresses (`SdmapSpec.PatternPairs`) instead of comparing each with
  each, so a build with thousands of endpoints or file paths takes less
  time. The links stay the same.
- `query impact`, `path` and `chain` follow code round a method up to where
  it goes on to it, then the method, then the rest. `impact` listed the
  method last; `path` left out what runs before a method on the way to its
  effects and gave effects that come later as on the way. A condition for
  going on to the method is one of the path. In `chain` without
  abstractions such code comes again behind the method (`resumed`).
- The effects of a `path` say whether they are only `possible`, as those of
  `impact` do.
- The query index has a new format: where code goes on to what it
  intercepts (`going_on`).

- `query chain` in a view with abstractions lists what an aspect uses after
  it goes on to the call behind what the call uses. What an aspect uses has
  the condition of the call that it intercepts, no longer an unknown one;
  what the call uses has one if the aspect may not go on.

- A build finds what the dispatched calls run once, keeps it in the map cache
  and hands it to the query index and to every output (`call_targets`). The
  cache has a new format, so the first build analyzes the snapshot again.
- `query chain`, `impact` and `path` follow whether code that intercepts a
  place goes on to it (`proceeds`): what is behind it is possible, or does
  not happen. Effects of code whose `intercepts` link is `heuristic` are
  possible, too.

- `SdmapCore.Query.Flow` follows a `throw` to its handler: a branch that
  throws what the method itself catches no longer ends in an exception, and
  a step after a check that may end the program depends on the check.
- The order within a method is in the reach library
  (`SdmapReach.Order`), so that the diagrams follow it too.
  `SdmapCore.Query.Flow.in_order/3` and `calls_to/2` pass on to it.
- A build adds the attribute `calls` to the links of entries whose method
  a framework runs on objects of known classes (`beans`), or behind which
  the code makes and hands over objects (`send(new PdfPort())`), and
  `SdmapCore.Query.impact/4`, `path/5` and `chain/4` go on from an entry
  only through the calls that serve it, forwards and backwards. Before,
  only the chain with abstractions did, and `GET /orders/list` and
  `GET /invoices/list`, served by one method of a common super class, each
  had the effects of both.

- `SdmapCore.Query.impact/4`, `path/5` and `chain/4` follow the code of
  an artifact that several applications contain only in the application
  the chain is in (rule 9 of the specification's "Following a chain",
  `SdmapReach`). Such code has a link to the event or table of each
  application; before, a chain from an endpoint of one application went
  on to the listeners and tables of the others, and what triggers a
  table of one application named the entries of the others. A chain that
  starts in the shared code still covers every application, each behind
  its own contract. The query index holds the applications that share
  code in a row `:homes` (`SdmapCore.Query.Index.homes/1`); a map in
  which no artifact is shared this way answers as before. The access of
  `SdmapCore.Query.Abstract.chain/3` has `home` and `behind`, and its
  `next` takes the application.
- `SdmapCore.Query.impact/4` and `path/5` go through the methods that
  receive a request or a message as they run: those that run while the
  sender waits before the listeners that run later (after a phase of the
  sender's transaction, or outside its thread). An effect that a listener
  of each kind makes is therefore not `later`; before, it was if the key
  of the later listener sorted first. Where a later listener stood
  before another one, the order of the effects changes with it.
  `SdmapReach.Concurrent.later/1` says when a listener runs.
- `SdmapCore.Query.impact/4` gives what a method that is entered on
  several beans reaches by a call on `this` as sure for each bean: where
  every `exposes`, `listens` and `handles` link of the method names its
  `beans` and nothing in the map calls it, the method of each of these
  classes runs. Before, each was only `possible`, as one of several that
  the call may reach. `SdmapCore.Query.Dispatched.mark/2` puts these
  methods on the links as a second mark, and `certain/1` reads it.
- `SdmapCore.Query.impact/4` gives the effects of code that intercepts a
  place only where it fails (an `intercepts` link with `phase:
  after_throwing`, such as the handler of an exception) as `possible`,
  unless the chain reaches them for sure another way. The specification
  says that such code runs only if the place fails; before, its effects
  stood at every place it intercepts as if they always happened.
- `chain`, `impact`, `path` and `aspects` follow an aspect that intercepts a
  step within a method: round the call there, outside of the aspects of the
  called method, or as a step of its own where the chain follows no call.
  The query index has a new format, so the first query after the update
  reads the map again.

### Added

- A reference to an element may be `TYPE:NAME` (`channel:OrderPlaced`),
  tried after `TYPE:KEY` and before the key and the bare name.
- `SdmapCore.Query.impact/4` also gives `repeated`: for each request,
  message or written data on the way, the effects that the code right
  behind it makes too while `downstream` holds them elsewhere, each with
  the methods that make it there, whether it is only possible, and its
  place among the effects in the order of the code. `downstream` is
  unchanged. The search looks at a method once more behind each other
  contract it is reached from; these visits have a bound of 100,000 of
  their own, and `cut` says when it is reached.
- Several analyzers may set the attribute `stored_as` of a class; `entity`
  wins over `embedded`.
- Enrichments may add to the attribute `containers`. Where two analyzers
  say different things about a type, the first one's stays, with the
  warning `conflicting_container`.
- Analyzers open the files of a source through its connector
  (`SdmapSdk.Analyzer.file_reader/2`): a connector with
  `SdmapSdk.Connector.file_reader/1` reads them from inside its items, such
  as the entries of a JAR; for any other source a file is an item.
- Enrichments may add to the attribute `steps` of a function. A step that
  shares only some of its nodes with one that is there is left out, with
  the warning `crossing_step`.
- `SdmapCore.Query.entries/5` falls back to the public API of BEAM code
  (`beam` contracts) as to the Java API, for a map that exposes nothing
  else, such as a library.
- The chain with abstractions (`SdmapCore.Query.chain/4`, option
  `abstract`) goes from each method that an entry's link names in its
  attribute `calls` only through the calls named for it.

- `query impact` and `query chain` follow a call to a method of an object
  that the code hands to code outside the map (a `calls` link with
  `handed: true`, such as `Task.run()` behind `executor.execute(new
  Task())`), at the place of the call that hands it over. What lies behind
  it is listed as possible, since the map cannot tell whether the code
  outside calls the method.
- A connector can deliver a source with parts (`SdmapSdk.Acquisition`):
  acquire writes each part as an entry `<source>/<part>` of the snapshot,
  and build analyzes it like a configured source.
- Enrichments of the attribute `graph` are joined with what the element
  has, so that several analyzers can describe the same graph data.

- `acquire` and `build` take the option `progress`, a function that gets
  each step as it happens (sources, cache hit or miss, analyzers with
  their own progress and diagnostics, the map, outputs), for a progress
  display. Outputs and the map do not depend on it.
- `build` reports when the key of the map cache is known, how many
  analyzers may run, and how far the check of the map has got over its
  elements and links.
- `build` passes analyzers the `nested` progress of the SDK and outputs
  their own `progress`, and reports both as events. Writing an output's
  files reports its progress the same way, in `files written`.

### Fixed

- `SdmapCore.Query.Aspects.runs/1` gives a listener that may not receive the
  message, such as one with a condition, as possible.
- `query impact` of a method marks the effects of code that intercepts it
  as possible where they are, as it does from an endpoint: those of an
  exception handler or of an aspect with a condition were shown as sure.
  Of a method that code round it may keep from running, its own effects
  are possible.
- An aspect of a method that a call may run is as possible as the method,
  unless it surely intercepts whatever the call may run. It was sure.
- What a listener does that may not receive an event, such as one with
  `@Profile`, is possible in `query impact` and `query path`.
- `SdmapCore.Query.impact/4` names the entries that trigger code which
  intercepts places as its effects do: also those of a callback of stored
  data and of an interceptor of a client, which were missing, and for a
  proxy no longer those whose calls do not pass it.
- An analyzer that finds an element without a name is reported with the key
  of the element and its result left out. It ended the whole run.
- `query chain` and sequence diagrams show that a condition is cut: of more
  than four conditions in one method, `…` stands before the innermost four.
  The outer ones were missing without a word.
- `query path` and `impact` name all decisions a step depends on. From the
  18th on, the outer ones were missing, so that `path` gave too low a number
  of decisions that must hold.
- The condition of a step no longer names a check that only throws or ends
  the program in place of the condition the step has: after
  `if (x < 0) throw …`, a call under `if (express)` runs `if express`, not
  `if x < 0`. Steps in a loop without an end have their conditions instead
  of `always`. This holds for `query chain` and sequence diagrams;
  `query path` names the decisions and loops there, too.
- A connector, analyzer, inferencer or output that throws or exits, or
  whose own process crashes, such as one that reads classes in parallel,
  is reported as crashed and left out, as one that raises was before. It
  ended the whole run.
- `query chain`, `impact` and `path`: a call passes a proxy if it is
  made on an injected object, also in the same class (`self.save()`),
  and not on `this` or on an object made with `new`, also where a super
  class or an inner class makes the call. Code that some calls pass and
  others do not is marked as possible.
- `query chain` and `query impact` put the code of an advice that runs
  after the place it intercepts (`phase` `after`, `after_returning` or
  `after_throwing`) behind that place and what it does, as rule 7 of the
  specification's "Following a chain" says. Before, every advice came in
  front of the place, so an event that an advice publishes after a method
  returns was listed before what the method writes.
- `build` analyzes maps of many sources faster and with less memory, with
  the same result (42 sources, 44,540 elements: 43 s instead of 155 s).
  Analyzers read the map found so far from a persistent term, if it fits,
  instead of copying it for each source, and the search for `matches`
  links copies only what it compares.

- `Query.impact/4` on a class of a large map no longer takes minutes (on
  a map of 163,003 elements: 22 s instead of over 25 minutes from the
  query index, 14 s instead of 170 s from the map server), with the same
  answers. The query index finds a row through a hash table instead of
  a binary search (`hash.bin` in place of `keys.bin` and `rows.bin`,
  store format 4, so the index is written again by the next `build`)
  and keeps the `intercepts` and `represents` links to each element in
  rows of their own. `impact` reads each row once (`Query.Index.cached/2`),
  resolves what intercepts an element once, skips that if the map has no
  `intercepts` links, reads only callers it has not seen, and ends the
  search without dispatch once it has found every effect.
- The map server reads the query index into memory instead of reading
  its files through a file server process for each question, which made
  questions to the server slower than without it. `QueryStore.open/3`
  and `Query.Index.open/3` take the option `memory` in place of `shared`.
- `build` no longer aborts the VM (`literal_alloc: Cannot allocate`) on a
  large map: the map is shared with the outputs as a persistent term only
  if it fits into the VM's literal area; else the outputs read it one
  after another.

- `impact` says for every trigger whether code of the map sends to it
  (`called`); it said so only for the element itself and `false` for the
  others.

- Contracts whose constant path segments do not fit the typed path
  variables of the other are no longer joined by `matches`.
- `chain` with abstractions does not list the call of a gRPC stub among
  the calls before a use (it is the request), and a use of an abstract
  method, such as a Feign client's, happens whenever it is called instead
  of under an unknown condition.
- `Query.chain/4`, `Query.impact/4` and the ways to an entry follow what
  intercepts code that itself intercepts, such as an aspect on an
  `@ExceptionHandler` method. Its effects were missing.
- The map shows what a method does after a call whose aspects change how it
  ends: advice that always throws keeps the caller from what comes next, and
  advice that catches the exception of a method that always throws lets it
  go on, which the map left out before. What cannot be told is possible
  (`runs: possible`).

### Added

- Each effect of `impact` says whether code of the map receives the
  request or the message (`received`).

- `matches` links with `basis: namespace` between a gRPC method of unknown
  namespace and those of the same address in a known namespace.

- `chain` passes, on a call that leaves code along a link with `clients`,
  the code that intercepts those clients (such as a gRPC channel's
  client interceptor) before that of the contract.
- Analyzers get the types of the analyzers of the build
  (`SdmapSdk.Analyzer.Input.analyzers`): every analyzer SDMap knows that the
  configuration does not exclude, sorted.

- `SdmapCore.Query.impact/4` for a class, a data type or a table gives its
  `information` (`SdmapCore.Query.Information`): the interactions that
  carry it and the screens, areas and UI elements that present it,
  following `maps` from a table and `copies` and `derives` to the
  classes whose values reach it.
- `chain` goes from an interaction, after what offers it, to the classes
  and data types it `carries`.
- `chain`, `impact` and `path` follow a callback's `reads` and `writes`
  with `entities` only where it runs for one of them (rule 8), and never
  where its code is reached otherwise: saving an Order reaches the audit
  table of orders, not that of customers.

- `chain`, `impact` and `path` run the callbacks of the entities that a
  read or write with `lifecycle` goes through (chain rule 8): before the
  access or after it, with their code followed, so that what a JPA
  listener writes is an effect of the method that saves the entity.
- `SdmapCore.Query.aspects/4` for a class names its callbacks (the
  objects of the class as a place) before what intercepts its methods.

- Enrichments may add entries to an element's `diagnostics`: the build
  joins them with those it has, without repeats and sorted, instead of
  leaving the contribution out. Every other attribute must still be new.
- Dialects (`SdmapSdk.Dialect`) are a kind of plugin: `SdmapCore.Plugins`
  registers them, the configuration's `dialects` gives them options or
  excludes one (unknown types and invalid options are configuration
  errors with JSON Pointers), and every analyzer gets the dialects of the
  run, sorted by type, in `SdmapSdk.Analyzer.Input.dialects`. The map
  cache's key includes them.
- Cross-cutting behaviour in the queries, as the specification's chain
  rule 7 says (`SdmapCore.Query.Aspects`, through
  `SdmapSdk.Aspect.Index.resolve/2`): `chain` (also with abstractions)
  passes the code that intercepts a method or a contract, from the
  outside in, and no proxy within one class; `impact` counts the effects
  of that code and finds its triggers through the places it intercepts;
  `path` leads through it. New `SdmapCore.Query.aspects/4`: what intercepts
  an element and where code intercepts. The query index holds where each
  piece of code intercepts (rows `places`); the store format is 3, so
  older stores are rebuilt.
- `SdmapCore.Query.complete/3`: the names and keys of the elements that
  start with a word, ignoring case, each once and sorted, cut to a limit,
  with the longest prefix that all of them share; the same with an index
  and without.

- `SdmapCore.Query.impact/4` and `SdmapCore.Query.path/5`, built on
  `SdmapCore.Query.Impact`: what an element sets off and what sets it off,
  as flat lists of triggers and effects over the whole map (searches that
  visit each method and contract once, without a depth), and the path
  between two elements with the decisions it depends on; a class, a
  component or a data type stands for its methods or the operations that
  carry it. `SdmapCore.Query.Flow.analyze/1`, `dependence/2`
  and `decision/2` give the decisions of a method's control flow with
  their branches, how each branch ends (an exception, an early return)
  and which decisions are loops; a `throw` counts as a way out of the
  method there. `SdmapCore.Query.Reach.to/2` is the reverse of `from/2`.

- Inferencers may return estimates of kind `match` (two contracts that a
  `matches` link joins), as the specification defines them.

- `SdmapCore.Matches`: after the analyzers, the build joins contracts whose
  address patterns overlap (the technologies `file` and `http`, by
  `SdmapSpec.Pattern`) with `matches` links, as the specification's
  "Matching contracts" defines them.

- Outputs get the map's inferencers (`SdmapSdk.Output.Input.inferencers`),
  `nil` if the configuration lists none.

- Inference stage (`SdmapCore.Infer`): after the analyzers, the inferencers
  that the configuration lists run one after another by type; their
  checked estimates go into the map's `inferencers` and `inferences`,
  apart from the facts, and outputs get them. A failing inferencer is
  reported and left out. Without listed inferencers the map is unchanged.
  The map cache keeps the estimates with the analysis (cache format 5).
- `SdmapCore.Query.chain/4` takes the option `label`: the text that names a
  method in the steps of the abstract chain (default: its name).

- `SdmapCore.QueryStore`: the query index in files. `SdmapCore.Build.run/3`
  with option `project` writes the index of the whole map and of each view
  into the cache directory (`index-<id>/`), once per map and views;
  `SdmapCore.Query.Index.open/2` reads it like an index in memory, row by
  row (`SdmapCore.Query.Index.Files`), checking each row it reads. `clean`
  removes it. `SdmapCore.Query.Index.entry_heads/1` and `entry/2` choose
  entries without reading their elements.

- `SdmapCore.Server` with option `project` opens the query index, if a
  build wrote it, instead of loading the map cache; option `shared` of
  `SdmapCore.QueryStore.open/3` lets any process read it. The views' shadows
  are rows of their index (`SdmapCore.Query.Index.shadow/2`) in both cases,
  and `status/1` reports where the map came `from`.

- `SdmapCore.ViewNames`: a build writes the names of the map's views to
  `views.txt` in the cache directory, the default first, for the shell
  completion of `--view`; `clean` removes it.

- `SdmapCore.OutputCache`: a build keeps an output that would write the same
  files again. Each output's entry in the cache directory holds its key
  (map, map head, views, output configuration, code) and the files it
  wrote with size and SHA-256; with the same key and exactly these files in
  its directory, the output is not rendered. The build report lists the
  kept outputs as `kept`; `cache: false` renders every output; `clean`
  removes the entries.

- A method that offers a contract in the chain with abstractions carries
  `calls`: the calls of its code that reach no contract.

- `SdmapCore.Query.chain/4` takes the option `abstract`: in a view with
  abstractions, the chain goes from contract to contract through the
  whole map (`SdmapCore.Query.Abstract`), reads of stored contracts
  included, and each use of a contract says
  under which conditions it happens (`condition`, from the methods'
  control flow, `SdmapCore.Query.Flow`), which calls without contracts come
  before it (`after`), which earlier use it follows on every path
  (`then`), and how the chain ends there (`end`: `data`, `no_provider`).
- `SdmapCore.Server`: the `project` function may also return the
  elements the view shadows; the server keeps them per view.

- `SdmapCore.Server.start_link/1` takes the option `project`, a function
  that projects the map onto a view. With it, the server keeps an index per
  view (`views` in the loaded map) and loads the map again when the
  configured views change.
- `SdmapCore.Query.entries/5` takes the option `all`: every contract, the
  public Java API included, without the fallback.

### Removed

- `SdmapCore.Query.Reach` moved to the library `sdmap_reach` (`SdmapReach`), so
  that outputs follow a call to the code that offers its contract by the
  same rules as the query.
- Visibility levels. The build no longer gives elements a level, filters
  the map per output, or hides elements that represent hidden ones: every
  output gets the whole map and the views. A configuration that still has
  `visibility`, a source's `visibility` or an output's `max_visibility` is
  rejected, and the error names each member to delete.
- `SdmapCore.Query.Index.new/3` became `new/2`, and `Index.at/2` is gone:
  the index holds the whole map.

### Changed

- `SdmapCore.Server` lets go of the loaded map before it loads a new one,
  instead of keeping both in memory. Questions wait for the new map. If it
  cannot be loaded, they get the error, no longer answers from the old one.
  `status/1` no longer has `reloading`.
- `query impact` is faster where it visits much of a map: its searches
  read methods without their control flow and pass methods they have
  visited before reading them, and the query index holds the links of
  each method in the order of its code (`SdmapCore.Query.Index.steps/2`),
  which was worked out for each question. The answers are the same. The
  format of the query index is 6, so an older index is rebuilt.

- Queries list what a method does in the order of its code
  (`SdmapCore.Query.Flow.in_order/3`): `impact`, `chain` (with and
  without abstractions) and `path` place its calls at their `call` nodes
  and its other links at their `lines`, so that an effect of the method
  itself no longer comes after everything it calls, and reads are no
  longer listed last. The body of a lambda counts where the lambda is
  used, the body of a `finally` at its last copy; a link without a place
  comes at the end.
- `impact` lists an effect that is made at several places where the
  fewest requests, messages and written data lie between: a table that
  a method writes itself no longer stands only under an event whose
  listener writes it too. An effect behind a dispatched call that the
  map proves to reach one method is no longer `possible`. Effects have
  the field `later`: the `phase` of the `listens` link of the listener
  that makes them (such as `after_commit`), or `asynchronous` for a
  listener that does not run in the sender's thread.
- The chain with abstractions gets the `reads` of a method with its
  other steps (`next`); its access has no `reads` function any more.

- Queries follow a dispatched call to the methods that the places making
  it can reach, as the outputs that draw the code show them
  (`SdmapReach.Dispatch`): `chain`, `impact` (both ways), `path` and
  `aspects` no longer go to every method that overrides or implements
  the called one, where the caller's control flow says which classes the
  object can be of (the beans of an injection point, a receiver, `this`,
  type arguments). Methods without code are followed as before, and so
  is every method where the control flow does not say. The query index
  holds what each dispatched call reaches and which calls reach a method
  (`SdmapCore.Query.Index.reaches/3`, `reaching/2`); its format is 5, so
  an older index is rebuilt. A function that projects a view for
  `SdmapCore.build/3` or the map server gets the links marked with what
  they reach and joins the marks where it makes one link of several
  (`SdmapCore.Query.Dispatched.merged/3`).

- Queries name code elements by the new types of the specification:
  `unit:KEY`, `function:KEY` and `namespace:KEY` instead of `class:`,
  `method:` and `package:`, also in `--type`.

- The outputs and the query index are made at the same time from the map,
  which they share as a persistent term instead of each copying it; the
  outputs are written one after another in the configured order, so the
  files are the same. Their start and progress events interleave.
- Analyzers that read nothing an analyzer before them in the order
  provides run at the same time (`SdmapCore.Order.batches/2`), on the map
  as it was before them; their contributions are merged in the order, so
  the map is the same.
- The map is checked against the specification on all schedulers, in
  about a hundred chunks; its progress comes after each chunk.
- The analyzers run in an order that follows from what they provide,
  read, fill and require (`SdmapCore.Order`), never from the names of
  other analyzers; the `matches` links are found as a step of that order,
  once every analyzer that adds contracts has run, so that analyzers can
  read them. Analyzers that wait for each other are reported
  (`analyzer_cycle`), and a contribution with a kind the analyzer does
  not provide is left out.
- The map found so far is sorted once after each analyzer that ran,
  instead of again for every analyzer that is asked whether it applies,
  and `matches` links are found on all schedulers, so the analysis takes
  less time; the map is the same.
- Analyzers read a snapshot file that an earlier analyzer of the same
  build read from memory, up to 2 GiB, instead of reading and checking
  it again.
- Renamed the Mix application `sdm_core` to `sdmap_core` and its modules from
  `SdmCore` to `SdmapCore`.

- Renamed from SDM to SDMap: the default map cache is `sdmap/cache`, and
  output directories are marked by `.sdmap-output`; `clean` no longer
  removes directories marked `.sdm-output`.

- `SdmapCore.Query.chain/4` follows the specification's chain rules for
  patterns: from a contract also to the contracts that a `matches` link
  joins with it, and from `data` that code writes on to the code that
  handles a `trigger` of the same address or joined by `matches`, instead
  of ending there (`SdmapCore.Query.Reach`). The abstract chain does the
  same.

- Queries follow `implements` links like `overrides` links: a dispatched
  call leads to the methods that implement the called method, too.

- The map cache file has format 4: its entry has no ranks any more, and
  its key no longer depends on visibility. Caches of format 3 are replaced
  on the next build.
- `SdmapCore.Query.chain/4` follows a call marked `dispatch: true` to every
  method that overrides the called one (following `overrides` links
  backwards, transitively, by key). Each step has the new field
  `dispatch`, `true` for such a method.
- A map cache hit no longer checks the whole cached map against the
  specification, twice: the map is checked before it is cached, and the
  cache file (format 3, `map-<key>.bin`) starts with a header holding the
  SHA-256 of the entry, which a hit checks instead. The entry is stored in
  Erlang's external term format and decoded with `binary_to_term` and the
  option `:safe` (no new atoms, no functions), after the digest check. On
  a map of 253,539 elements and 485,577 links, reading the cache took
  about 260 s and now takes 3.7 s; `sdmap query` with a cached map took
  295.5 s and now takes 13.0 s. Cache files of earlier formats count as a
  miss and are removed by the next build. With `--verbose`, the log has
  the time of each step of a cache hit. The entry also holds the rank of
  each element: the position of the least restrictive visibility level at
  which `SdmapCore.Build.filter/4` shows it.

- `sdmap query entries` lists the contracts of the specification's
  interaction concepts (`operation`, `channel`, `trigger`) with the methods
  that realize them, found through the realization links; the types
  `http_endpoint`, `remote_endpoint`, `message_channel` and
  `scheduled_job` are gone.

### Added

- `SdmapCore.Query.entries/5` lists only the map's exposed contracts: the
  public Java API (technology `java`) only if the map has no other
  contracts, with `fallback: true`. Options `technologies` and
  `exported` select contracts.
- `SdmapCore.Server`: keeps the map of one configuration in memory, loaded
  only from the map cache, as one `SdmapCore.Query.Index` for all visibility
  levels. Before each question it compares the configuration file and the
  snapshot manifest with what it saw last; when the map's cache key
  changed, it answers from the loaded map marked stale and loads the new
  map in the background once the cache has it.
- `SdmapCore.Query.Index`: the elements and links of a map indexed in an ETS
  table, so that `find`, `show`, `links`, `entries` and `chain` cost about
  as much as their answer. `SdmapCore.Query` answers from an index or from
  lists alike, with the same results.
- `SdmapCore.Build.ranks/3` and `SdmapCore.Build.visible/3`: the rank of each
  element, and the elements and links of a level from the ranks, the same
  as `SdmapCore.Build.filter/4`. `SdmapCore.Build.head/2`: the part of the map
  document that comes from the configuration and the manifest.

- `SdmapCore.Query.chain/4`: the chain of interactions from a method or a
  contract, depth first: calls in the order of the code, the contracts the
  code uses, and across a contract to the code that offers a contract with
  the same contract id. `data` and `configuration` contracts end a chain;
  each element is expanded once.

- The build runs an analyzer after those it names in `runs_after/0` while
  they are ready to run; it still runs if they never do.

- `SdmapCore.Query`: `find`, `show`, `links` and `entries` on a filtered map,
  sorted by stable keys and cut to a limit; elements are named by id, id
  prefix, `TYPE:KEY`, key or name. `SdmapCore.Build.map/3` takes
  `cache: :only`, which reads the map only from the cache and returns the
  error `no_map` otherwise.

- Map cache (`SdmapCore.MapCache`): the build keeps what the analyzers found
  in the configured `cache` directory (default `sdmap/cache`), keyed by a
  digest of the snapshot without retrieval times, the configuration the
  analysis depends on and the MD5 of SDMap's analyzing code. A build of an
  unchanged snapshot then skips the analysis and gives the same result. An
  unusable cache file is reported as warning `invalid_cache` and the
  snapshot analyzed again; a cache that cannot be written as warning
  `cache_not_written`. `SdmapCore.build/3`, `SdmapCore.build_map/3`,
  `SdmapCore.Build.run/3` and `SdmapCore.Build.map/3` take `cache: false` to
  analyze in any case. The log (level info) names the time of each
  analyzer and of the whole analysis.
- `SdmapCore.clean/1` (`SdmapCore.Clean`): removes the output directories that
  carry SDMap's marker, the map cache's own files and the snapshot's manifest
  and blobs; an output directory
  SDMap did not create is reported as `not_removed` and kept.

- Views: outputs get the configured `views`, or the default views
  `augmented` (all abstractions, if the map has any) and `code`, with their
  layers and abstractions resolved (`SdmapCore.Build.views/3`). A configured
  view whose layers no element has is reported as warning `empty_view`,
  one that names an abstraction no representing element has as warning
  `unknown_abstraction`.
- The visibility filter hides an element that represents others unless all
  of them are visible, along whole chains of representers.

- `SdmapCore.build_map/2` and `SdmapCore.Build.map/2`: the map of a build
  without rendering outputs; `SdmapCore.Build.filter/4` is public, for
  callers that show the map at a visibility level.
- Initial project skeleton.
- Loading and validation of the project configuration, with errors that
  point into the file.
- Snapshots: content-addressed blobs, a canonical manifest with provenance,
  integrity checks on read, and pruning of unreferenced blobs.
- Acquire: runs connectors per source, honors the `frozen`, `pinned` and
  `refreshed` modes, and keeps a failing source's previous entry.
- Build: runs analyzers in dependency order with isolated failures, checks
  every contribution, assigns visibility per source, validates the map
  against the specification, and renders each output filtered to its
  `max_visibility`.
- Output directories are replaced completely on each build, but only if SDMap
  created them.
- Build applies the enrichments of analyzers to elements of earlier
  analyzers. A contribution whose enrichments name an unknown element, have
  an invalid layer name, or set an attribute that the element already has
  (or that two enrichments set) is reported and left out.
- Build keeps a visibility level that an analyzer set on an element if it is
  more restrictive than the level of the element's source; a level the
  configuration does not know counts as its most restrictive level.
- Analyzers with `"enabled": false` in the configuration do not run. The map
  lists each configured analyzer with the version of its plugin and its
  status (`ran`, `failed`, `skipped` or `excluded`), and outputs get the
  list in `SdmapSdk.Output.Input`.
- Analyzers start on their own: every analyzer of the plugins is a
  candidate, and one that the configuration does not list runs when it
  applies to what earlier analyzers found. The map lists every analyzer,
  with the status `not_applicable` for those that did not apply.
