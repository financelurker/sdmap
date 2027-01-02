<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Changelog

All notable changes to `sdmap_uml` are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- The constructs that the analyzers leave out of an element (`not_evaluated`) are one gap with
  each of them in it.
- A function that is known by its arity has its parameters, types and result in its label if its source
  code is known: `place(order: Order.t(), opts)` for `place/2`. `SdmapUml.Signature` has the parts of a
  label: `name/1`, `parameters/1`, `typed/1` and `by_arity?/1`.
- A label that goes on in another line keeps `()` beside its name.
- Namespaces that are folders nest by their `/`, and the units of a file are shown without it
  (`Owner` for `src/app/owner.ts::Owner`).
- A sequence of code says `no listener in the map` or `no provider in the map` at a contract that
  nothing in the map receives; it ended there without a word. `SdmapUml.Requests.unserved/2`
  says it for the calls of a method.
- Sequence diagrams show a listener that waits for the transaction at the end of the one that
  a `TransactionTemplate` begins, and of an inner one before the rest of the outer one.
  Without a transaction it stands where the event is sent if it runs then, else a note says
  that it does not. `SdmapUml.Requests.listens/2` gives the listeners of a contract.
- A sequence of code shows what its methods read, write and require, as the one of contracts does, and
  what a routine of a database does that they call. Every method says where the depth ends its calls.
- `SdmapUml.Requests.groups/2`: the handlers of an event by when they run, all of which get it.
- What a pipeline runs for its elements stands in `loop for each Order`, or in `opt if
  present`, no longer as `(possible)`. What waits for the end of the transaction stands in
  `loop for each … sent` if the event is sent again and again.
- In a sequence diagram, a method that receives a request or message says `goes on, not
  shown` where its own calls lie below the depth shown.
- Sequence diagrams show a listener that waits for the transaction where that ends, behind
  what the sender does after it sent the event, and in `opt if … was sent` if it only
  sends it sometimes. Where nothing fixes the order of several listeners, a note says so.
  `SdmapUml.Requests.order/2` tells it, `ends/2` which wait, and `handlers/2` gives listeners in their order.
- `SdmapUml.Requests.place/2` also says at which steps a method itself reads and writes
  data (`accesses`) and what the framework sends once it is over (`returned`, `ended`).
  `handlers/2` says when each handler gets a message.
- Sequence diagrams say when a listener runs that does not just as the message comes, such as
  `(after commit)` or `(possible, if #order.paid)`. What the framework sends once a method is
  over stands behind its other steps, and in `opt if it fails` if only then.
- `Gaps.brief/1` words the gaps of several elements by weight: first what hides one
  effect, then all libraries with unknown effects in one line, with each place.
  `Gaps.at_elements/2` gives them so, `Gaps.all/1` each for itself.
- A sequence diagram shows of a method behind a contract only what the link of the
  method names for it (`calls`, `uses`), as it does for the entry of the diagram.
- `SdmapUml.Frames.read/2`: the branches, loops and error paths of a method as frames
  for any notation. `lines/5` writes the same frames for Mermaid.
- `SdmapUml.Aspects.unstored/1`: the callbacks of a write in a transaction that only
  reads are only possible. `callbacks/3` has the `access` that they belong to.
- `entry` and `leaves` of `SdmapUml.sequences/4`: the contracts that the flow of an
  entry requests or sends to, however deep and also through what code of the map
  takes on, each with whether that code exists (`open`) and whether the flow
  reaches it always, on some ways through the code or only possibly (`happens`).
- `SdmapUml.Effects.reached/5`: what the methods of a map reach outside the
  application, which the component diagrams and the sequences read.
- `SdmapUml.Interceptors`: what intercepts the methods of a map, by method.
- `SdmapUml.Use` says whether a behaviour always uses a contract (`happens`) and
  whether only code in front of it does (`ahead`).
- `SdmapUml.Layout.Groups` lays out what the behaviours of a bean use in a frame for
  each set of behaviours that use the same, with one line into it (`groups` of the
  right region). `ports` of a behaviour now lists only those on its left.
- `SdmapUml.Gaps`: what the analysis reports about an element, in words, for every
  output. Sequence diagrams have a note where they show a method or class with
  such a gap.
- `SdmapUml.Effects.runs/4`: what runs with the methods of a map without a call
  of theirs (callbacks, and what intercepts their steps), for
  `SdmapReach.Effects`.
- `SdmapUml.Names`: names as short as they can be while they tell the items of an
  answer apart.
- `SdmapUml.Choices`, and with it `SdmapUml.Sequence`, shows what a call with one
  of several texts does as an `alt one of 2 texts`, and what only some of its
  texts bring about in an `opt`. Before, all of it stood in a row, as if each
  call did everything.
- Diagrams and data models mark a table that only SQL in the code names and nothing in the map defines:
  `invoice (known only from SQL)`.
- A data model (`SdmapUml.DataModel`) has up to 400 tables instead of 30, and
  `omitted` counts the tables and classes that are missing.
- A class diagram (`SdmapUml.Structure`) has up to 400 classes instead of 60.
  `SdmapUml.Mermaid.structure/1` leaves out the last ones where the text would
  be longer than Mermaid draws (`max_text/0`), and its note says how many
  are missing, or `at least` how many.
- `SdmapUml.Structure.part/2` and `with_parts/2`: what a class adds to a
  structure, made once for all structures that show it.
- `SdmapUml.Structure.root/2`: the first box of a structure with what it
  refers to, for viewers that find the others themselves.
- `SdmapUml.Frames` draws the blocks of a control flow (`SdmapReach.Blocks`)
  as frames of a Mermaid sequence diagram, for every diagram that has them.
- `SdmapUml.Sequence` puts the calls of a method into the branches, loops
  and `catch`es that make them, at each place that does, instead of each
  once in a row. The comment that these are not shown is gone. A diagram is
  never longer than what Mermaid draws.
- `SdmapUml.Sequence` puts the frames of an aspect round the body of a
  lambda that a dispatched call runs and round the call of a method without
  code, too.
- `SdmapUml.Sequence` puts code that runs in parallel into a `par` fragment
  and notes where the method waits for it. `part/1`, `part/2` and `note/2`
  give their texts to outputs that draw sequences themselves.
- `SdmapUml.Aspects.objects/1`: the classes that an interceptor holds for,
  if it does not hold for all, also in the detail of its frame. An entry
  of a sequence diagram may have the `beans` of its link.
- `SdmapUml.Mermaid.escape_wrapped/1` for the labels of frames, which
  Mermaid wraps. `SdmapUml.Sequence.dispatches/4` for a part of a map.

- `SdmapUml.Sequence.sides/2` says whether a method follows a link before or
  after it goes on to what it intercepts, or both.
- `SdmapUml.Sequence` draws the frames of what intercepts a step of a method
  (`at_steps/2`): round the call, or alone at a step that the diagram does
  not show, such as a read of a field.
- A frame names what intercepts its code (`after_throwing · before
  Audit.log`), and a sequence has a frame for that round the call of the
  code. An entry of `SdmapUml.Aspects` has it in `round`, and `code/1` gives
  entries, no ids.

### Changed

- `SdmapUml.Effects.code/3` and `SdmapUml.Build.full/3` give what the diagrams of a map read of
  its code, once for all diagrams. `SdmapUml.sequences/4` takes the former instead of what the
  calls run.
- `SdmapUml.Layout.Arranged.keeping/3` has large packages laid out beside each other, on all
  cores.
- `SdmapUml.Layout` arranges diagrams whose boxes and labels have the same sizes and whose
  lines join the same boxes once. `SdmapUml.Layout.Arranged.keeping/2` takes what the last
  rendering arranged and gives what to keep for the next.
- Sequence diagrams and the uses of components leave out what a method does not do for the
  constants that a call gives it, and show each such call with its own steps in their order.
- A line that runs straight on through several points counts as one when its label is
  placed, so the label lies at the middle of all of it and fewer places are looked at.
  On a long line the places near its ends are looked at too.
- Placing the label of a line stops looking at a place once it cannot be better than
  the best so far, and so takes fewer steps where little room is left. The places are the same.
- `SdmapUml.Effects.own/1` is now `SdmapReach.Effects.numbered/1`, and
  `SdmapUml.Effects.reached/5` gives sets of effects as `t:SdmapReach.Places.t/0`.
- Diagrams say "(possible)" of a link that the analyzer is not sure of, no longer
  "(heuristic)".
- A use of a contract and the `leaves` of a sequence have `happens`: `:always`,
  `:conditional` on some ways through the code only, or `:possible`.
- `SdmapUml.Effects.facts/4` finds what the outputs of a map read of its code once for all
  of them, and `reached/5` the effects as each output tells them apart, in one pass.
  `SdmapUml.Build.build/3` takes these (`context/2`, `own_uses/3`). `runs/4` takes the
  callbacks instead of finding them again.
- What runs at a call beside its flow stands in lines instead of one long text: the
  event once (`also possible on persist:`), and below it a line for each.
- `SdmapUml.DataModel.index/3` works out once what a table or class adds to every
  data model that it is in, and takes the resolver that classes are read through.
- An edge of `SdmapUml.Structure` says which member of its box it starts at
  (`member`).
- `SdmapUml.Choices.parts/4` and `SdmapUml.Sequence` show the texts of a call under
  the conditions of the calls that make them (`alt if on`), where these tell which
  text it is, instead of as `alt one of 2 texts`.
- What intercepts a call is no longer a frame in a frame. `SdmapUml.Aspects.placed/2`
  says for every diagram what stands at a place: code whose flow the map knows is a
  step before or after it or goes round it, anything else a text such as `also:
  Transactions (propagation requires_new)`; `items/1` gives the steps in the order
  they run and `note/1` the text at a step, such as `on persist`. `frames/1`,
  `json/1` and `code/1` are gone. `SdmapUml.Sequence` draws steps as messages
  (`«aspect» check()`, `«callback» stamp() · on persist`), a `rect` only for
  code that goes round the call, and the rest as notes. Where nothing says in
  which order interceptors run, a note says `order not known among 2`.
- Of a method that accesses entity objects at several steps with different
  events, the callbacks are `(possible)` at each: the map does not say which step
  makes which event.
- The data models of tables that are in many of them take about a third of the
  time: the box of a table is made once for all models.
- An interceptor that a framework provides for one type, such as the validation of
  a class, is a frame of its own in sequence diagrams (`Validation of Order`),
  with frames for what intercepts it, at most five such interceptors deep; class
  diagrams show what intercepts it at the type.
- The layout of a wide diagram takes less time, with the same result: a line
  to a box no longer looks at every box of its row (`SdmapUml.Layout.Shelves`),
  and a packed box no longer at all of the free room (`SdmapUml.Layout.Skyline`).
- A request with `synchronous: false` is an open arrow, beside what the method
  does until it waits for the answer.
- `SdmapUml.Requests.place/2` joins the calls of a fluent chain to the one
  that a link names, on both sides of it.
- `SdmapUml.Requests.place/2` places a link with `nodes` at the calls that it
  names, whatever else their lines hold. A call that does more, of a method
  of the application or one that runs a function, keeps its place and the
  link stands `behind` it.
- `SdmapUml.Structure.Layout` and `SdmapUml.Structure.Route` are gone: the
  web map lays out class diagrams and data models itself, when it shows
  them. `SdmapUml.DataModel.of/2` gives a `SdmapUml.Structure` without a
  layout, with how many of its boxes are tables (`sides`) and which class
  belongs to which table (`maps`). `SdmapUml.Structure.member_text/1` gives
  the text of a member.
- A sequence diagram places a use at its `nodes`, where it has them, and not
  by its line.
- The overview of a part with many beans and the diagrams of tables take
  less time: each looks up the boxes and references it needs instead of
  going through all. The result stays the same.
- A call that an aspect makes both before and after it goes on to the call
  it intercepts is there twice in a sequence diagram, no longer only before.

- Sequence diagrams show for a dispatched call only the methods that it can
  reach, as the queries and the web map do, where the map tells: for a field
  with a `@Qualifier` the one bean, no longer every implementation.
- A sequence diagram shows what an aspect does after it goes on to the call
  (a step `proceed`) behind the call, no longer in front of it.

- `SdmapUml.diagrams/3` and `SdmapUml.sequences/4` take what the calls of the
  map run from the caller, if it has it.
- A frame says where the code that intercepts does not always go on to what
  it intercepts (`never proceeds`, `may not proceed`), and what is behind
  it says so: `ship() (possible)`, `ship() (never runs)`. A call that never
  runs has no calls of its own in a sequence.

- The frame of an interceptor that only the run decides about says so, in
  activities and sequences: `AuditAspect.check (possible)`.
- "Uses & effects" of a bean shows of a dispatched call only what the
  methods that it reaches use (`SdmapReach.Dispatch.reached/2`), and of a
  method behind entries alone what their links name (attribute `calls`).

- The sequence diagram of an entry shows of a dispatched call only the
  methods that the entry's link names (attribute `calls`).

### Fixed

- A sequence diagram says "possibly no implementation in the map" where some of what the map
  describes was not read.
- `SdmapUml.Sequence` no longer fails where a listener with a transaction of its own sends an
  event to one that waits for the end of it.
- The labels of lines in structure diagrams lie beside their line and cover
  no box, other line or other label where there is room. Before, almost every
  label lay on its own line. The lines run vertically for a bit where they leave and
  enter a box, so the gaps between layers are higher.
- A sequence diagram does not go on behind a call that does nothing since nobody uses its
  result (`unused`).
- Diagrams show a handler of an error only where the error may occur, and without
  "if the call fails" where it always does.
- Callbacks of an entity that run only when it is created, or only when it is
  updated, read `one of 2` or `(possible)` where it is saved. Before, both
  were shown as sure. Where the call only creates or only updates, only those of
  that are shown.
- The frames of code that intercepts a call say `order not known among 2` where
  nothing tells which runs first, and `one of 3` of the handlers of an error.
  Before, they stood inside each other as if the order were known.
- Sequence diagrams go on from a request or message to the code that only a
  pattern joins with it, marked `(possible)`. Before, they ended there.
- Classes and components of the same name in one diagram (`SdmapUml.Build`, sequence
  diagrams, `SdmapUml.Mermaid.structure/1`) are told apart by their outer class, their
  package or their source, by the new `SdmapUml.Names.apart/3`. `SdmapUml.Structure.Node`
  has the name with its package as `whole`.
- A call of a method that several repositories share (`save` in a generic
  service) shows the repository of the object, not an empty alternative, and
  its transaction and table.
- The label of a line between two parts no longer lies on a box when it moves
  back from the margin of the diagram.
- The box of a bean in a class diagram (`SdmapUml.Structure`) has the fields of
  the classes that it represents, and their references. Before, it had none.
  A resolver answers `{:represents, id}` for it.
- `SdmapUml.Sequence` puts a constructor where the code creates the object,
  not behind the calls that follow it.
- `SdmapUml.Cleanups`: a `close()` that fails after an exception has a way of
  its own, on with that exception.
- Sequence diagrams mark the message to a listener that may not receive it
  as `(possible)`, such as one with `@Profile`.
- A class whose name ends with `$`, such as the object of a Scala class, is
  named `Order$` in every diagram, not `Order.`, and its constructor has a
  name.
- Sequence diagrams: a call passes a proxy if it is made on an injected
  object, also in the same class (`self.save()`), and not on `this` or
  on an object made with `new`, also where a super class or an inner
  class makes the call. Code that some calls pass and others do not is
  marked as possible.
- Mermaid shows no garbage such as `¶-ß` in the label of a narrow frame:
  brackets and `λ` stand there as they are.
- Mermaid draws no part of a sequence over another where a call runs only a
  lambda that makes no calls: a note stands in its frame.
- The sequence diagram of the code view shows a contract that a method
  uses where its code uses it, among the method's calls
  (`SdmapReach.Order.in_order/3`), as its first line says. The contracts
  of a method stood behind all of its calls, in the order of their names.
- The structure diagram shows the event of each application where
  several applications of a map have an event of one class, as code of a
  JAR that both contain publishes it. Such events inside a process were
  joined like a topic on several brokers: the bean of one application
  showed the event of the other, without its own listeners. What a
  behaviour of one application reaches through such code is what the code
  uses of that application, not of the others (`SdmapReach.others/2`).
- The sequence diagram of the code view names the lifeline of a contract
  with its technology behind the name, `OrderPlaced (spring_event)`, as
  the view with abstractions does, also the contract the diagram starts
  at (`GET /orders (http)`). Since contracts have short names, a class and
  the event of its name were two lifelines of one name.
- Diagrams name an event as the map does. The rule of their own, which cut
  the class at its last dot, made `Order>` of an event with a type
  argument (`AfterSaveEvent<Order>`).
- Two different events whose classes have the same name stay two contracts
  of a component. A channel in several namespaces is one by its address,
  not by its name.
- The sequence diagram of the code view (`SdmapUml.Sequence`) follows code
  that several applications of one map share only in the application the
  diagram starts in, as rule 9 of following a chain says. Before, a method
  of a shared JAR published into the channel of every application, and
  the diagram of one application showed the listeners of the others.
  `crossings/2` gives each use the applications in which the method uses
  another contract instead (`others`).
- Class diagrams call only a `dataset` with the `shape` `table` a table, any
  other one a dataset.
- `SdmapUml.Sequence` marks a call as `(possible)` that runs only if an
  aspect round a call before it lets the method go on.

### Added

- `SdmapUml.Sequence.proceeds/2` and `SdmapUml.Aspects.code/1`: where methods go on to what they intercept,
  among their calls, and the code of a frame, for diagrams drawn elsewhere.

- `SdmapUml.Lambdas`: which calls run a lambda of the method (`calls/1`),
  and a control flow with streams where they are read (`at_runs/2`).
- `SdmapUml.Cleanups`: a control flow as a diagram draws it, with code that
  the compiler copied to each way out of a `try` only once.
- A library shows what none of its packages shows, such as the screen of
  a web page that an OTP application ships, in a package "Other", as an
  artifact does.
- A library shows its resource files as a package "Resources", by their
  paths in the library below the folder that all of them share, such as
  `app/index.html` for the file `priv/app/index.html` of an OTP
  application.

- Data types of JSON schemas are a package "JSON schemas" and draw as
  classes with the stereotype `object` or `enumeration`; in a structure,
  a field whose `ref` names another data type is an association to it,
  `0..*` if `repeated`, `1` if `required`, `0..1` otherwise. A data
  type's fields come from the attribute named like its layer, no longer
  only from `grpc`.

- The public API of BEAM code (`beam` contracts) is not drawn as an
  interface of the component, like the Java API: the modules show their
  functions.
- An entry whose link names the calls that serve it (attribute `calls`,
  such as a command of a command line run by one clause of a function)
  shows only these calls of each method it names in its sequence
  diagram.

- The commands of a command line that an artifact serves (technology
  `cli`) are its interface "CLI", each by its words without the
  program's name, such as `query entries`.

- Libraries that an artifact needs but does not bundle are a group of
  their own, "Not bundled".
- Components with `behaviours`, which represent modules of an OTP
  release, lie in a frame per stereotype, such as "Analyzers" or "Gen
  servers", before the other frames, instead of all in "Components". An
  application lies in "Setup", as a Spring application class does.

- A BEAM behaviour is a class with the stereotype «behaviour»; its
  callbacks are operations with the stereotype «callback», optional ones
  with the property `{optional}`.

- `SdmapUml.DataModel` shows a graph database too: the kinds of nodes and
  relationships that a `dataset` with the attribute `graph` is connected
  to, and the classes stored in them. The component diagram lists them in
  "Database" with their properties. Classes that Spring Data Neo4j or
  Neo4j-OGM stores as nodes have the stereotype `entity`.
- A library with namespaces of its own, such as an application of an OTP
  release, holds its code in the component diagram, nested by the names
  of its namespaces. The libraries that Erlang/OTP and Elixir ship
  (`otp: true`) are a group of their own, "Erlang/OTP and Elixir", and
  `depends_on` links are labelled "depends on". A `depends_on` link that a
  path of others implies is not drawn (transitive reduction).
- `SdmapUml.Lambdas.receivers/1`: the call that gets each lambda and
  function reference of a control flow, read from the data flow, in any
  language.
- `SdmapUml.Dispatch`: in a lambda's body, a call on no field of its own
  is narrowed by the field read where the lambda is created
  (`Optional.ofNullable(strategies.get(key)).map(s -> s.run(in))` runs
  only the beans of `strategies`).
- `SdmapUml.Dispatch`: a call on `this` runs the methods of the caller's
  class and below, or of the class given to `targets/6`, never a lambda.
  `variants/1` names, for each method that makes such a call, the classes
  below its own that inherit it and run other code there.
- `SdmapUml.Dispatch`: what a dispatched call may run, for each class of
  the map that its object may be of (the call's `receiver` or a class
  below it that may have objects), the method that runs for it, its own
  or the nearest inherited one, and each lambda that implements it. A
  field of the caller's class that the call is made on narrows the
  classes to beans where it gets beans injected, and to those with its
  type arguments where it has some. A call on neither a field nor a known
  receiver, in a method that creates lambdas implementing the called
  method, runs those lambdas alone. Classes below the receiver come from
  their `super` and `interfaces`, and from `implements` and `overrides`
  links of their methods.

- User interfaces: what a node presents has `object_errors`, whether it
  shows the validation errors of the object as a whole.
- `SdmapUml.Requests.contract_name/1`: how diagrams name a contract (a gRPC
  method without the package of its service).
- `SdmapUml.Requests`: which call in a method's control flow makes each of
  its requests and publications (a gRPC stub call exactly, otherwise the
  client library call on a line of `lines`, with its fluent chain), and
  which code handles them (`SdmapReach.offerers/2`).
- Sequence diagrams frame a message to a contract that leaves code with
  what it passes there (rule 7): what intercepts the clients it goes
  through (`clients`), outside what intercepts the contract with
  `side: "out"`. `SdmapUml.Sequence.aspects/2` gives `outgoing` for it, and
  `crossings/2` the clients of each use.
- Sequence diagrams show the call of an abstract method that requests or
  publishes to a contract itself (a declarative client, such as a Feign
  interface) as a plain message with its contracts below it, instead of
  a fragment that says nothing in the map implements it.
- `SdmapUml.View.project/3` keeps the clients that a visible call names in
  `clients` in every view that selects one of their layers, without
  shadowing what they represent.
- The UI structure diagrams record the hints of an element's offers
  (`event`, `target`, `swap`) per address.
- User interfaces: members and structure nodes carry what they present
  (`presents`, with the fields shown, edited and whose errors are shown),
  interactions what they carry (`carries`), and outcomes their feedback.
- A dispatched call that nothing in the map implements, such as a
  Spring Data repository method, also has the frame of its callbacks in
  sequence diagrams, round its `alt` fragment.

- `SdmapUml.Aspects.callbacks/3` gives, by method, the callbacks round its
  reads and writes through the life of entity objects (`lifecycle`), as
  a frame "Callbacks · Order" with the events and the callbacks before
  and after; `SdmapUml.Sequence` draws it round the call, inside the frames
  of what intercepts it, with the calls of the callback methods.
  `SdmapUml.Sequence.aspects/2` now returns the interceptors and the
  callbacks.

- `SdmapUml.Ui`: the user interfaces of a map grouped by the folder of their
  screens, with each group's flow (states, transitions, shared areas once),
  the structure and diagnostics of its screens, and its interactions with
  requests, serving code and outcomes; `SdmapUml.Ui.mermaid/1` writes the
  flow as a `stateDiagram-v2`.

- `SdmapUml.Aspects`: the frames of cross-cutting behaviour, shared by the
  web map and Mermaid sequence diagrams, sorted by stage and with the
  methods of one interceptor class merged into one frame.
- Sequence diagrams (`SdmapUml.Sequence.mermaid/8`, `aspects/2`) frame the
  calls that `intercepts` links reach, with advice methods as messages.
- Data model chains (`SdmapUml.DataModel`, `chains`): the members that
  stand for the same data, a column, the field that maps to it and the
  properties derived from that field; a computed property is in the chain
  of each field it reads. `SdmapUml.Structure` carries them.
- The data model of a table (`SdmapUml.DataModel`): one diagram with the
  database on the left (the table and the tables it reaches through
  foreign keys, with their columns, `{PK}` and `{FK}`) and the
  application on the right (the class diagram of the entity that maps to
  it, and the projections derived from it, each property as `/name:
  Type`). A dashed `maps` line leads from each entity to its table, and a
  `«derive»` line from each projection to its entity. The class diagram
  shows a JPA `@Embeddable` with the stereotype `embeddable`.
- An edge for events names the class of each event (`types` in
  `SdmapUml.Edge`), and a line for one event carries that class as a
  `card` (`SdmapUml.Layout.Path`): its box beside the line, drawn smaller,
  so that the event's data structure reads once one zooms in on the
  line. A bean that publishes or listens to an event lists the fields of
  its class under it (`fields` in `SdmapUml.Use`), as it does for a gRPC
  message.
- Events between the parts of a component are lines between them, as
  calls are: all lines between two parts are one line (kind `:bundle`)
  from afar, then one per kind, then one per event (`single`); each path
  carries the zoom `levels` it is drawn on and the `split` spacing from
  which its lines lie apart. The lines between two parts share one
  corridor, side by side, and neighbours keep room between them for the
  ports at both ends. Each end of a line for one event leads on to the
  beans of its part that emit or consume the event (feeds marked
  `line`), so a bean has a socket or ball for an internal event too.
- A folder that a behaviour reads or writes has the shape `folder` (see
  `SdmapUml.Use`), a single file still `file`.
- Files and folders as interfaces of a component: the files and folders
  (datasets of the technology `file`) the artifact reads or writes are
  the required interface **Files**, in the compartments `read`, `write`,
  `read/write` and `unused`, each by its path and the patterns of the
  files in a folder (`/exchange/invoices/ {}.xml`); the folders whose
  arriving files start the artifact (triggers of the technology `file`)
  are the provided interface **File triggers**. A bean names a file
  trigger it handles `«file» /exchange/invoices/ *.xml`.

### Changed

- Diagrams show the name of the map for a configuration source and a
  gRPC method; their own rules for both are removed. A gRPC method in
  several namespaces is one by its address, and two methods of one name in
  two packages show their packages.
- Calls that prepare a message and calls into a client library are recognized
  by the attributes of the map (`builder`, `standard_library`), no longer
  by Java names.
- Diagrams draw tables, shorten and merge operations and name interfaces,
  packages and frames by the attributes `shape`, `short_name` and
  `shown_in`, no longer by the technologies SQL, gRPC and others. A map of
  an earlier version shows general names until it is built again.
- Constructors, static initializers and lambda bodies are told by the
  attributes `kind` and `access`, no longer by their names in Java.
- The stereotypes `entity` and `embeddable` of a structure come from the
  attribute `stored_as` that the analyzers write, no longer from names of
  JPA and Neo4j annotations, so classes that XML mapping files map and
  nodes without an annotation of their own have them too. The fields of
  gRPC messages refer to each other by `ref`, as those of JSON schemas. A
  map built before shows neither until it is built again.
- The classes that a structure reaches through a list, a map or a wrapper
  come from the attribute `containers` that the analyzers write, no longer
  from names of Java, Spring and Reactor types. A map built before it has
  the attribute shows no associations through such types until it is built
  again.
- Class diagrams and data models with many lines are laid out in about
  half the time, with the same result.

- `SdmapUml.Dispatch` and `SdmapUml.Sequence.implementations/2` moved to
  `sdmap_reach` (`SdmapReach.Dispatch`), unchanged, so that the core's
  queries can use them.

- `SdmapUml.Dispatch.targets/5` (before: `targets/6`, with a position)
  finds the object of a call from where the control flow says it comes
  from (`on`, `from`) instead of the fields read on the call's line: a
  field of `this`, also an inherited one or one read into a variable
  before; a getter of `this`; calls of methods outside the map that
  start there (`list.iterator().next()`, `map.get(key)`,
  `provider.getObject()`). Where the `injects` link names the beans of
  that field or method (`points`), the call runs for exactly those,
  also for a bean that is no component (made by a `@Bean` method or a
  `FactoryBean`) or a lambda. A narrowing that would leave no target
  does not apply.
- The lines of class diagrams and data models run twice as far from the
  boxes they pass, or down the middle where the boxes are closer
  together, and boxes side by side stand further apart, so that two lines
  fit between them.
- The contracts a behaviour uses through the methods it calls are found
  from the strongly connected components of the calls, once for all
  methods, instead of by a search for each method; the diagrams are the
  same.
- Renamed the Mix application `sdm_uml` to `sdmap_uml` and its modules from
  `SdmUml` to `SdmapUml`.

- Where an interaction is offered names the element's kind and label,
  such as `layout › link “Find owners”`, instead of its local name with
  the message key; the local name stays where there is no label or it
  already ends with it.
- An element without a label but with a message key (`label_key`), as
  when the bundle lacks the text, shows the key as its label in the
  structure, transitions and where interactions are offered, instead of
  nothing.

- Class diagrams of data structures (`SdmapUml.Structure.Layout`) and data
  models (`SdmapUml.DataModel`) route their lines with an orthogonal router
  (`SdmapUml.Structure.Route`, after Wybrow, Marriott and Stuckey 2009):
  each line runs around the boxes, at least the clearance (the font size)
  away from them, with few bends, crossing other lines only at a cost;
  lines on the same track are spread apart. Ports sit where the line can
  run straight to the other box. A data model is routed as one scene, so
  that the `maps` lines go around the boxes of both sides. Lines no
  longer run in lanes along the edge of the diagram.
- A layer of a class diagram that would be much wider than the diagram
  is high wraps into several rows.
- An association that runs both ways between two classes is one line
  without arrow heads (kind `:both`), labelled with its role and multiplicity.
- Data model: a projection shows a property once, also when it is
  computed from several fields, and a DTO's or record's property is typed
  by its accessor or field.
- `SdmapUml.Use` names the data structure a contract carries by its
  `structure` (the key of the message's data type or of the event's
  class) in place of `fields`, a list of `name: type` lines; a contract
  with a structure has a slot of a fixed height in its region.
- The supporting parts of a component (the groups below its layered
  rows, such as Code or Templates) get their lines like the other parts:
  each edge to or from one is drawn with its ball, socket and line
  instead of being listed only in the panel. Only edges between two
  interfaces stay relations without a line.
- Lines between parts keep clear of the delegations beside them and of
  the lines fanned out at the ends of others: a bundle of lines straight
  down between two rows keeps a track from a delegation that leaves the
  same border, lines along a top or bottom border are spread with room
  for the fanned-out lines of each, and a straight line's label lies in
  the gap below all boxes of the upper row.
- `SdmapUml.Node` marks a node that represents code (a bean) with
  `representer: true` instead of carrying the represented code as
  `levels`; the layout draws such a node without the code it stands for.
- The package **Events** holds only the events inside an artifact that
  nothing publishes or listens to; the others show as lines between
  their publishers and listeners and as contracts of their beans.
- The event interfaces of a component are called **Emitted events**
  (was **Events API**) and **Consumed events** (was **Listened
  events**).
- A contract that a behaviour reaches through a method of its own class
  (such as a private helper) is its own use, no longer `deep`; only what
  a method of another class uses is `deep`.
- A part is as wide as the lines that meet it on one zoom level need,
  not as all lines of every level together, and parts in one row are as
  high as the lines between them need.
- The package of the resource files bundled with an artifact is called
  **Resources** (was **Files**). The **Database** no longer lists files
  and the **Jobs** no longer list file triggers; they are in the new
  interfaces **Files** and **File triggers**.

- The spacing of a component diagram grows with its parts: once the
  parts are mostly over ten gaps long, the margin, the gaps between
  parts and rows, the tracks of the lines and the component's ports
  with their labels are a whole multiple of their usual size (`scale`
  in `SdmapUml.Layout.Port`), so that they stay visible when a large
  component is zoomed out to show it whole.

- Lines between the rows of a component keep two tracks from the parts
  (`SdmapUml.Layout.Rows`): the lines of a gap lie in its middle, and a
  line that runs only below lower parts of its row starts two tracks
  below them, not below the highest part. Edges that skip a row run in
  lanes on the side nearer to their parts, left or right, two tracks
  from the parts.

- The boxes of a row keep their own heights (`SdmapUml.Layout.Rows`): a
  part was as high as the highest of its row and mostly empty. An edge
  between neighbours meets them within the shorter one; the label of a
  vertical edge lies in the gap below the row. The delegations at a
  part's side start half `side_spacing` below its top, and the part is
  only as high as their rooms.

- A part widens only on the sides where the lines to its beans run.

- A behaviour with more than six contracts on one side (`@bus_min`), or
  more than its height holds ports for, gives them one port in its
  middle: `bus: true` in their `behaviour_port`.

- The card of an interface with children, such as the database, is a
  packed class diagram of them at full size (inner `scale` 1).

### Fixed

- A sequence diagram shows the body of a lambda that a dispatched call may
  reach as one alternative, labelled as `SdmapUml.Sequence.alternative/2`
  says (`Client λ:12`), with the calls it makes. Each of its calls was an
  alternative of its own, a body without calls was missing, and
  `SdmapUml.Sequence.mermaid/8` raised a `KeyError` where the body made a
  dispatched call itself.
- A line of a class diagram or data model no longer runs diagonally where
  a part of it shrank to nothing before the line moved away from boxes.
- The layout of a class that refers to itself by several fields no longer
  fails where both ends of a line fall on one point.
- Of several elements that represent one element (the fragments of a
  file), the one with the smallest id shadows it in views, whatever the
  order of the links.
- A bean no longer shows a method as a behaviour that another element
  represents (a `@Bean` method that a setup box stands for, such as a
  gRPC channel, stub or interceptor, an HTTP client or a message
  template): the method shows once, at its own representer.
- The same gRPC method in several namespaces (one per profile) is one
  entry of the bean that serves it and of the component's "gRPC API",
  with its short name, as it already was among the uses of a behaviour.
  `SdmapUml.Build.same_operations/1` is public for the outputs.
- "Other" no longer lists an operation that a behaviour of the component
  already shows among its uses; an empty "Other" goes away.
- The messages that an interface's operations carry give the interface no
  second port.
- Setup components of kind `descriptors` list the classes they stand for
  by name, without behaviours.

- A behaviour that requests the same gRPC method in several namespaces
  (such as a target that depends on the Spring profile) shows it once
  under "Uses & effects", like a channel on several brokers, instead of
  once per namespace under the same name.
- Sequence diagrams: the call of an abstract method that requests or
  publishes itself, such as of an OpenFeign client, costs no level of
  depth, so its request and the interceptors that frame it show at
  `--depth 1`.

- Component diagrams: a delegation that leaves the bottom of a part and
  the lines between that part and one below keep a track apart where only
  a place between whole track steps along a narrow part is clear; they
  ran close beside each other there.

- Data models of a `JOINED` inheritance hierarchy: a class's own table is
  the one that holds the fields it declares itself (`CardPayment` →
  `card_payment`), not whichever sorts first, and foreign keys to the class
  follow it; a table shows the entity whose own table it is (the root on
  the root's table); and a `maps` line runs from each class to each shown
  table it stores its objects in (not to the tables of its collections).
- Lines of class diagrams and data models that run side by side near the
  corner of a box are spread apart without moving into the room kept
  free around the box.
- A component no longer fails to lay out when an event between two of
  its parts has no name; such a line has no class beside it.
- The lines of many events between a wide part and a narrower one that
  run straight from one to the other stay on both parts' borders where
  they fan out, instead of ending beside the narrower part.
- A line between two parts that ends on the side of a part away from the
  trunk of its lines to the beans (an event emitted to a part on its
  left, or consumed from one on its right) crosses over within the part:
  the part is wider by a lane per such line on that side, the upper the
  line the further out its lane. Before, those lines ran outside the
  part's border and came back in over its top.
- A line from a part's port that goes around a box in its way shares
  the actual gaps above and beside its bean with the other lines that go
  around it there, a lane each and at least two paddings clear of the
  boxes. Before, its lanes were fixed shares of a nominal gap, so lines
  ran right beside the next bean or along the top of the beans in a row.
- The lines between two parts of a component that fan out (several
  kinds or events in one corridor) keep a track from a delegation that
  leaves the bottom of a part: the corridor runs between two tracks of
  its gap, its end moves along the part by its whole width, and where the
  part is too narrow for that the delegation moves instead. Before, its
  outer lines could run close beside the delegation.
- In an artifact without Maven coordinates, a Spring application event
  is an event inside the artifact (the namespace of such an artifact is
  its source), and a channel without a namespace (such as a Kafka topic)
  is one to other systems, in Consumed or Emitted events; before, it
  counted as inside the artifact.
- An edge straightened between neighbouring rows no longer moves its end
  next to another line on the same side of a box (`SdmapUml.Layout.Rows`):
  where that end would come closer than a track to a delegation or edge
  already there, the other end is tried, else the edge runs through the
  gap. Found by the random diagram property with seed 10.

- Only the contracts a method offers (`exposes`, `listens`, `handles`)
  make it an entry of its bean. A method that also writes a table, calls
  another service or needs a value (such as a service that uses
  JdbcTemplate) was shown as an empty entry named after that table or
  service, without its flow; it is a public operation again, and the
  table or service is one of its effects.

- The packages of data types (such as **gRPC messages**) are packed
  (`SdmapUml.Node` member `packed`, `SdmapUml.Layout.Diagram.arrange/5`
  option `pack`): each class at the highest free place, by file and name,
  40 units apart, about four thirds as wide as high. The edges between
  data types, which come from the code generated for them, are no longer
  routed but kept as relations that viewers show for a selected class. In
  the package of 102 messages of `proto-google-cloud-pubsub-v1`, they had
  put 34 classes side by side in one layer: the package was 15 times as
  wide as high and 8 % of it held classes, now 60 %. The classes have no
  empty compartment of operations.

- `SdmapUml.Sequence.implementations/2` (and so `dispatches/2`) lists, in
  place of a bridge method (such as the `handle(Object)` that javac adds
  to a class implementing `Handler<String>`), the method it calls and the
  methods that override that one. A dispatched call through a generic
  interface no longer ends at the synthetic bridge.

### Removed

- `SdmapUml.Node` fields `levels` and `level`, `SdmapUml.Layout.Box` fields
  `levels` and `level`, and the `:levels` line style: outputs no longer
  draw several levels in one box.

### Changed

- **Ports level by level:** a bean that serves an interface of its part
  has a port of its own (`SdmapUml.Layout.Port` field `bean`), one level
  smaller, at the height of the first contract the interface lists. A
  part's feed now ends where that port meets the bean, with its ball or
  socket end as `glyph`; the bean has feeds of its own from its port to
  its contracts. Diagrams with such beans keep room for their ports
  around them, a bean keeps room between its border and a region beside
  it for those lines and their arrows, and a part keeps a margin between
  the trunks of its lines and its border.

- Parts in a row are as wide as their content: rows are no longer
  stretched to the widest. Lines between rows now take tracks in an
  order that keeps them from crossing where the narrower parts leave
  their ends at different places.

- An interface of a component knows who uses each of its entries
  (`SdmapUml.Node` field `users`, `SdmapUml.Node.entry_elements/1`). Its
  ports are one per row, the main one at the row that uses most entries,
  each with its row's share ("15 of 23", `SdmapUml.Layout.Port` field
  `share`).

- Nested ports: each part of a component that a delegation reaches has a
  port of its own there (`SdmapUml.Layout.Port` field `inner`, without a
  label), a ball or a socket like the component's, and the delegation
  runs straight from the component's port to it. Delegations to a
  border lie as far apart as their ports need, parts are as high and as
  wide as the lines that meet them need and no more, and a line entering
  a part from above keeps clear of one that leaves the part above it.

- One rule for the sides of ports: left what starts the component, right
  what it needs. "Listened events" is now a provided interface (a ball
  on the left), the "Events API" with the channels it publishes to a
  required one (a socket on the right).

- A «component» lays out its parts in rows by layer (`SdmapUml.Layout.Rows`,
  `SdmapUml.Node` field `row`): entry (Web, gRPC, Jobs), core (Services,
  Components) and data (Persistence), with the other groups as supporting
  tiles below. Edges between parts run at right angles in the gaps
  between the rows, nested instead of crossed. Its ports delegate to the
  part that uses them most (paths of kind `:delegation`); further users
  get secondary ports and paths (`secondary`), and the main port notes
  them ("+2 more"). The interfaces lie as cards outside the frame beside
  their ports (`SdmapUml.Layout.Port` field `card`).
- The Events API is split by use: published channels stay in the
  provided **Events API**, listened channels move to the required
  **Listened events**, so the component offers events on the left and
  consumes them on the right.
- Channels inside the artifact (such as Spring application events) yield
  edges of the new kind `:event` from publishing to listening methods.

- Diagrams name contracts without what their technology or package
  already says, written out in full: the gRPC API lists `Greeter/Chat`
  for `io.sdmap.greeter.v1.Greeter/Chat` (two methods that would then share a
  name keep their full names), the regions beside a bean list
  `OrderPlaced`, `orders` and `DB_HOST` (their technology is shown below
  them), a bean's entries `«kafka» orders`, and Other `Orders/Place`.
  Field types of data types use the name of the type in the map
  (`OrderStatus`), unless two types share it; types the map does not hold
  keep their full names. The map keeps every full name.

- A channel in several namespaces (such as a topic on a broker per
  profile) is one contract in the regions beside a bean and among its
  entries.

- Channels have regions of their own instead of **Other**: the package
  **Events** holds those inside the artifact (such as Spring application
  events) as artifacts with their technology as a stereotype and their
  simple name, `«spring event» OrderPlaced`; the provided interface
  **Events API** holds those to other systems, in the compartments
  **publish** and **listen** (a channel used both ways is in both, one
  used neither way in **unused**). The same channel in several
  namespaces, such as a Kafka topic on a broker per profile, is one
  entry, and edges to each of them end at the interface. Named
  compartments are `SdmapUml.Node` member `sections`; `owns` holds the
  further elements a node stands for.

- The **Environment** interface lists what the environment provides:
  environment variables first, then files («file») and system properties
  («system property»), each named without its technology. Command-line
  arguments, and system properties that only stand for an argument of
  the same name, are left out: how a value reaches the process belongs
  to a runtime view. The map itself keeps every `config_source`.

- A configuration key lists its profiles in one property, such as
  `{profiles default, prod; required in prod}`.

- Boxes whose lines are entries of a list (the Configuration keys and the
  Environment, `SdmapUml.Node` member `wide`) grow up to 80 columns wide
  before their lines wrap, instead of 48.

- Attributes show their stereotypes, as operations do.

- The behaviours of a bean are its methods: those that offer an entry and
  its public operations, no longer a box per entry. The entry is a
  contract in the region left of the bean. They lie one below the other,
  those that use the same contracts next to each other, and from seven on
  in one titled box at full size instead of a grid drawn smaller; the
  bean grows as high as they need.

- Sequence diagrams label messages to methods with parameter names and
  result (`SdmapUml.Signature.label/1`) instead of the parameter types alone.

- Sequence diagrams: a message to a listener whose `listens` link has
  `synchronous: true` (such as a Spring event listener) is a synchronous
  arrow, and so is the message to its channel.

- `SdmapUml.Layout` breaks text too wide for its box into lines instead of
  shortening it with "…": the box grows in height. A line breaks at the
  last good place that keeps at least half of it (after `.`, `$`, `#`,
  `/`, `,` or a space, before `(`, at a camelCase hump, after `_` or
  `-`); the lines after the first of a member are indented by two
  columns. Only text longer than 12 lines is still shortened, and its
  last line keeps the `full` text. All behaviour boxes of a bean are as
  high as the longest name needs; each has the lines its name goes on in
  as `continued`. The names of the levels of a box stay on one line.
- New `SdmapUml.Layout.Text.wrap/3` breaks a text into such lines.

- A method inherited from a library type (attribute `inherited`) is no
  alternative of a dispatched call; without implementations in the map, a
  call of it is a plain message.

- Sequence diagrams and `SdmapUml.Sequence.implementations/2` follow
  `implements` links like `overrides` links: a dispatched call may reach
  the methods that implement the called method, too. Class diagrams leave
  both out.

- Sequence diagrams follow a call marked `dispatch: true` of an extension
  point (an abstract method, or one that other methods in the map
  override) to the methods with code that it may reach, in an `alt`
  fragment named after the called method, with one alternative per
  method (labelled with its class), also if it is only one, since more
  may be on the class path at run time. An abstract method that nothing
  in the map implements gets an `alt` fragment that says so. A call of a
  method that nothing overrides stays a plain call.
  `SdmapUml.Sequence.dispatches/2` lists them, by call, and
  `SdmapUml.Sequence.implementations/2` by called method.
- `overrides` links are not drawn as edges: the generalizations and
  realizations of the classes already show them.
- Follows the specification's contracts: the HTTP API holds the
  `operation` elements that the map serves (`exposes`), Database the
  `dataset` elements (columns from the attribute `sql`), Jobs the
  `trigger` elements (schedule from the attribute `schedule`). Sequences
  start at `exposes` and `handles` links; a method's contracts come from
  every realization link. The edge to a job now leads from the code that
  handles it.

### Added

- **Lines from a part's ports into it:** a part of a component with inner
  ports has `feeds` (`SdmapUml.Layout.Box`): from each inner port to each
  contract beside its beans that the port's interface lists (a request
  and response message, a topic, an endpoint, a table), along a trunk per
  port beside the part's inner diagram, a track apart, and round beans
  that lie in the way. The part gets room beside its inner diagram for
  the trunks. A contract that a bean only reaches through calls gets no
  line; the part that uses it itself has one.

- `SdmapUml.Node` has `level`: the name of a node's own level among the
  levels an output adds (default: its first layer).

- **Contracts beside a bean:** `SdmapUml.Node` has the bean's `behaviours`,
  each a `SdmapUml.Member` with the contracts it `uses` (`SdmapUml.Use`: the
  element, its name, side, technology, shape, category, whether it starts
  the behaviour and whether it lies only deeper in its flow). The uses
  come from the method's own links and those of the methods it calls,
  also through implementations, without entries of other beans.
  `SdmapUml.Layout` puts two regions beside such a bean
  (`SdmapUml.Layout.Box` fields `frame` and `regions`): left, titled
  "Triggers", what starts its behaviours (`exposes`, `listens`,
  `handles`); right, titled "Uses & effects", everything else they use or
  bring about, reads and needed values included; each contract once, as
  near the behaviours that use it as room allows, and a port on each
  behaviour (`ports`) for the line to it. An operation that a behaviour
  serves and that carries messages (such as a gRPC method) shows as its
  request message, with a line per field, and right below it its
  response, which goes back to the caller (`SdmapUml.Use` `shape:
  "message"`, `back`, `operation`, `fields`); without messages in the
  map, the operation itself.

- `SdmapUml.Structure`: the **data structure** of a method (its parameters
  and result), a class or a gRPC data type as one flat class diagram:
  every class of the map it reaches, once, with fields, associations with
  role and multiplicity (containers such as `List`, `Optional` and `Map`
  unwrapped), enum constants, gRPC message fields and generalizations;
  at most 60 classes. `SdmapUml.Mermaid.structure/1` writes it as a Mermaid
  `classDiagram`.
- `SdmapUml.Signature.label/1`: a method as the code reads it, with
  parameter names and result, such as `findById(id: long): Optional<Owner>`.
- `SdmapUml.Sequence.methods/7`: the methods a sequence diagram sends
  messages to, in order.
- `SdmapUml.Structure.Layout.layout/1`: a data structure laid out as a
  class diagram for viewers that draw it themselves: the root on top, the
  classes in layers below it, each edge orthogonal from border to border
  (out of the side at the row of its field where it can, with at most
  one corner), edges that point back up in lanes right of the diagram,
  labels next to the arrow heads, and no edge through a box.

- Class boxes show **generic types**: a field's `generic_type`, a method's
  `generic_parameters` and `generic_returns`, where the map has them, such
  as `-owners: List<Owner>` and `+findById(long): Optional<Owner>`.
  `SdmapUml.Build.simple_type/1` shortens every name inside type arguments.

- `SdmapUml.Sequence.alternative/2`: the label of an alternative of a
  dispatched call; for the body of a lambda the class, `λ` and its first
  line, such as `Client λ:12`. Sequence diagrams use it.

- `SdmapUml.Prepare`: the calls that only prepare a message (those of the
  builder of a data type with a Java class). Sequence diagrams show a
  run of them as one note "Prepare <message>" on the caller;
  `SdmapUml.Sequence.tree/7` and `SdmapUml.Sequence.mermaid/7` take the
  builders as a new, optional argument.
- `data_type` elements: a package per technology ("gRPC messages" for
  `grpc`) with a class per message or enum, its kind as stereotype and
  its fields (type, `repeated`, `map<key, value>`, `= number`) or values
  as attributes.
- `intercepts` links are drawn as dependencies labelled `intercept`.
- A component that represents methods shows the contracts of those
  methods and their classes as its level; one that represents another
  component (a gRPC service its bean) shows the contracts of that one's
  code. The new frame "gRPC", after "Web", holds components with the
  stereotype `grpc_service`.
- Served operations get a provided interface per technology: "HTTP API"
  for HTTP, "gRPC API" for gRPC, "<technology> API" for others; gRPC
  methods no longer appear in "HTTP API".
- The frame "Setup" holds a frame for each technology's setup (such as
  "gRPC") with a box for each thing it builds: its kind as stereotype and
  its configuration as attributes. The setup of the artifact itself is no
  box.
- `SdmapUml.View.project_with_shadows/3`: the projection and, for each
  element hidden by a representing element, the element that shows it.

- `SdmapUml.Sequence.entry_points/2` takes only the map's exposed contracts
  (see `SdmapSpec.Contract.exposed/2`): the public Java API only if the map
  has no other contracts. The HTTP API interface leaves out `java`
  contracts; the classes show their public methods.
- Sequence diagrams cross contracts: a request or a published message
  goes to the contract as a lifeline of its own and on to the methods that
  serve the operation or listen on the channel under the same contract id
  (`SdmapUml.Sequence.crossings/2`); messages on channels are asynchronous
  (open arrows). Methods that `listens` on a channel are entry points.

- `Box.level`: the name of a box's own level, for boxes with levels.
- Levels of abstraction per box: `SdmapUml.diagrams/3` takes the full map
  besides the view, and a component that represents code (a Spring bean)
  then shows the contracts its code realizes (endpoints, jobs, channels,
  remote endpoints), then its public operations, and carries the levels
  below it (`Node.levels`): the represented classes with all members, down
  the chain of representers. The layout keeps the box's size for every
  level and draws a lower level as small as it must be to fit under the
  box's header (`Box.levels`), which names the levels in a line of style
  `:levels`.
- `SdmapUml.View` (and `SdmapUml.view/3`): the map as a view shows it, with
  the components of its selected abstractions in place of what they
  represent and their links moved to them; along a chain of representers
  (a gRPC service, its Spring bean, its class) the highest selected one
  wins. Components are framed by stereotype: Web, gRPC, Services,
  Persistence, Setup, Components.
- `SdmapUml.Sequence` and `SdmapUml.sequences/3`: sequence diagrams of the
  map's entry points (methods of `exposes` and `schedules` links) from its
  `calls` links, in their `order`, a given number of levels deep, with
  lambda bodies inlined, recursion marked and at most 500 messages, as
  Mermaid `sequenceDiagram` text.

- The interfaces of a component in UML notation: the HTTP API as a provided
  interface (a ball on the left border), the database and the configuration
  as required interfaces (sockets on the right border), each labelled with
  its name and count and carrying the layers of its content. Nodes mark
  them with `port`; the layout places them as `SdmapUml.Layout.Port`s on the
  root component's box and keeps room for them; the Mermaid flowchart of a
  component links them as circles ("provides …", "requires …") to the
  nodes that hold their content.

- The UML diagram model built from a map: a component per artifact with its
  HTTP API, code, database, configuration, templates, jobs, files and
  libraries; a package diagram of the code and a class diagram per package,
  with stereotypes, members and relationships.
- Nested layout of the diagrams in integer units: inner diagrams drawn at
  1/4 of the size of the box around them, a layered layout with edges
  routed around boxes, and text shortened with "…" where it does not fit.
- A package diagram of more than 40 packages is laid out as a nearly square
  grid, ordered by dependency layer, instead of one very wide row. Its edges
  are not routed; each box lists them as relations, so that a viewer can
  show those of a selected package.
- Mermaid text of every diagram, with all names from the map written as
  entity codes.

### Changed

- Plain getters and setters (methods with the `property` attribute of the
  data model) are no longer operations. The field they read or write shows
  them instead, as `{get}`, `{set}` or `{get; set}`, in class diagrams and
  in the new state compartment of a bean (`Node.attributes` of a
  representer: its public properties, by name).
- A bean (a box with levels) shows a box for each of its behaviours, its
  entries and its public operations, in place of the lists of its
  contracts and operations (`Box.behaviours`, with name lines of style
  `:behaviour`): up to six in the bean, two side by side, more in a grid
  inside one box titled "Behaviour (n)" (style `:behaviours`), drawn at
  least `scale/0` times smaller; entries first, then operations by name.
  Viewers draw each behaviour's flow in its box. `Box.state` is the band of
  the bean's state compartment. Mermaid diagrams keep the lists.

- Java packages nest by name, and folders of templates and files by path:
  a package holds its classes and the packages below it. A path that holds
  nothing but one path below it is merged with it (`com` → `example` →
  `utils` becomes `com.example.utils`); a node is named by its path below
  its parent. A path without an element of its own gets a node id from the
  group and its full path.
- Boxes without edges and the grid of many packages are laid out in rows
  the highest first, in the width (of a few candidates) that needs the
  least area, so that rows have less empty space.
