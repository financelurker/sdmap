<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Changelog

All notable changes to `sdmap_webmap` are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- Functions of Elixir and Erlang show their parameters, types and result if the source code of the
  release is known, and the panel shows descriptions with their line breaks.
- A label that goes on in another line keeps `()` beside its name: `OrderService.` and `cancel()`.
- Types and decorators of TypeScript are shown without the file or the package that they are from.
- A dependency without a scope says that it is optional, as one on an optional application of Erlang
  or Elixir is.
- A sequence and an activity show a listener that waits for the transaction at the end of the
  method, or of the lambda of a `TransactionTemplate`, that begins it, however deep the event
  is sent; where that is, a note names the method. Without a transaction, a sequence shows the
  listener at once or says that it does not run.
- The sequence of a routine of a database, and of a method without code such as one of a repository, has
  what it reads and writes.
- All the listeners of an event run. An activity shows a fork with a way for each, or one
  after another in a known order, and a sequence shows each of them. They were a choice of one
  of them, and `one or each of`. What a broker delivers stays so.
- What a pipeline runs for each element is no longer `(possible)` in an activity and a
  sequence; a listener that waits for the end of the transaction stands in `for each … sent`
  if the event is sent in a loop. A step of a pipeline names the code behind its contract.
- A sequence shows a listener that waits for the end of a transaction that begins with the method
  behind its other steps, and with `if … was sent` if it is only sent sometimes.
- An activity says `listeners in any order` where nothing fixes the order of several, and a
  sequence no longer says so where the map gives the order. Listeners stand in the order in
  which they run. Several that run at once were a choice of one of them in a sequence.
- An effect that happens in another thread, for which nothing waits, says `asynchronous` in the
  panel and beside a step, and what lies behind its contract says it too.
- A sequence diagram shows what a method itself reads and writes, as a step of its own at
  its place in the code. An activity shows it at the step that does it, no longer only at
  the frame of the whole method.
- What the framework sends once a method is over (an event that a listener returns, a
  record for a dead letter topic) stands behind the other steps of a sequence and behind
  the activity, with "if it fails" if only then. It was nowhere among the steps.
- A step to a listener says when it runs, such as `(after commit)` or `(if #order.paid)`.
  The list of what lies behind a contract names the condition too.

### Changed

- A method that starts many tasks, or calls one with several implementations many times, is
  drawn in a time that grows with them, no longer with their square.
- The diagrams of large packages are laid out on all cores.
- Writing the web map again after a change arranges only the diagrams in which a box, a label
  or a line changed. The others lie as they did; they are kept beside the activities in the
  map's cache. kafka-clients spends 1.9 instead of 10.5 seconds on its diagrams.
- Writing the web map of an application with many methods that do different things for the
  constants given to them takes less time: 85 instead of 105 seconds for the 129,000 elements of
  an application with Hibernate. The time no longer grows with such methods times tables and
  contracts.

### Fixed

- An activity and a sequence say `no listener in the map` of a message that nothing receives.
  They said `no provider in the map`.
- A call of an interface with one implementation is shown as possible where a class that could not
  be read may implement it too.
- The web map says "possibly no provider in the map", and so for implementations, entries and
  receivers, where a class file or an artifact could not be read: it may be there.
- Code after a call that can throw nothing, in the same `try`, is no longer shown as conditional
  (`unless … is thrown`): the analysis says which calls throw nothing (`throws: false`), except where
  something that intercepts the called method, such as the commit of a transaction, may throw.
- A click on a note, on what comes before a step or on stored data inside a sequence drawn in another marks
  the frame of that sequence. It selected its method, but nothing was marked.
- An activity names a routine of a database as it is called, no longer `artifact.place_order()`.
- An activity shows what `or`, `orElseGet`, `orElseThrow` and `ifPresentOrElse` of an `Optional` run as steps
  of its pipeline (`if none, use`), and a sequence has it under `if none`.
- A message to a listener in the class that sends it is an arrow back to its own lifeline,
  with its text. The arrow had no length and no text.
- The data flow of a table no longer lists entries that use a generic service with the
  repository of another table.
- A web map no longer stops at times in Chromium when one jumps to another element. What
  lies far beside the screen is not painted any more: it made the picture that the browser
  moves up to half a million pixels wide.
- The labels of lines in structure diagrams lie beside their line and cover
  no box, other line or other label where there is room. Before, almost every
  label lay on its own line. The lines run vertically for a bit where they leave and
  enter a box, so the gaps between layers are higher.
- A call whose result nobody uses has no effects beside it if it does nothing then.
- One sees at every zoom level where the selection is: where it is too small to be drawn,
  the smallest box drawn around it has a dashed blue frame, and the lines of its links
  begin there. A link to an element too small to be drawn ends at the box around that.
  What lies in that box can be clicked as ever.
- A sequence diagram shows an asynchronous message as an open arrow without a reply, as
  nothing comes back to who sends it. Several listeners of one message stand in a frame
  `par one or each of, order not fixed`, no longer as alternatives.
- The lines from a selected element to those it has links with end at the borders of both,
  and between two lines of one box they run left of the texts. Before, they ran from centre
  to centre, across the names.
- A sequence diagram leads on to the method around a lambda that takes a message, such as from
  a queue in memory. It said that there is no provider in the map.
- No line of an activity runs through a condition, a guard, an effect or an object any more,
  and no guard covers another text: the ways back into a loop and past a branch go round all
  that stands beside the steps, and a guard looks for a free place along its line.
- Component diagrams, activities and sequences say "conditional" of an effect that the
  called code causes on some of its ways only. Before, it looked as if it always happened.
  The line below a contract shows how sure the effect is and "deeper" even where its
  technology has a long name.
- Sequence diagrams show the branches, loops and error paths of the code in frames,
  as `sdmap diagram` does, and a call in each branch that makes it. Before, all calls
  stood in one row, as if each always ran.
- A sequence that one zooms into far enough to open it in its own room, also one
  in another map, shows its lifelines again.
- Diagrams show a handler of an error only where the error may occur. Of the
  callbacks that run when an entity is created or updated, they say that one runs, or
  show only the right one where the code tells which it is.
- A component diagram shows all effects of a behaviour that `sdmap query impact` names,
  also those of filters, aspects and callbacks. What only code in front of the
  behaviours causes stands in a frame of its own, "Effects of code in front".
- Component, activity and sequence diagrams say "possible" of an effect that may not
  happen, the same ones as `sdmap query impact`.
- The data flow of an element leaves out what a thread does before it waits for the
  first message, as `sdmap query impact` does.
- A table that joins others (`+2 joins`) in an activity diagram shows its data model.
- Sequence and activity diagrams say `order not known among 2` of code that
  intercepts a call where nothing tells which runs first, and `one of 3` of the
  handlers of an error.
- An activity diagram shows the condition of a decision whole, a long one on two
  lines. Before, it was cut after 36 characters. Conditions and guards no longer
  cover a step, what stands beside one or each other.
- The panel lists all effects of a step or a method in an activity diagram, with
  the filter, once the step or its `+ 3 more` is selected. Before, those after
  the sixth were nowhere, only their number.
- A sequence diagram shows a call of a class that is no bean where it leads on to
  a bean, data, a request or a message, on a lifeline of that class, with its flow
  inside. The panel says how many other calls of such classes are left out, and
  a `ref` frame whose flow is still too small to draw how many steps it holds.
  Before, all of them were left out without a word.
- Classes of the same name in one activity, sequence, class diagram or group of boxes
  are told apart by their package.
- The shape of a table says how many tables and how many classes its data model
  has, as `85 tables, 58 classes`, and that of graph data its graph types. Before,
  it called all of them classes.
- A step of an activity diagram that calls or reaches more than eight others says
  how many more, as `+ 3 more`, and the panel lists all of them once the step is
  selected. Before, the others were left out without a word. What it reaches
  also counts what its helpers reach in parallel and by dispatched calls (marked
  as possible where there are several targets), and helpers are followed however
  deep, not only four calls (as in the flows).
- A call of a method that several repositories share (`save` in a generic
  service) shows the repository of the object, not an empty alternative, and
  its transaction and table.
- Hits of the search that have the same name are told apart: by their class,
  with its package if that does not suffice, or by the artifact they are in.
  The lists of the panel tell nested classes without a name and artifacts of
  the same name apart in the same way.
- The search shows all hits, with their number, in portions as one scrolls.
  Before, it stopped at 30 and did not say so.
- Methods of the same name in a list of the panel, or in a chain of calls, show
  their class, as `CartApi.get(id: Long)`, with its package where two classes
  share their name. The filter finds them by it, too.
- The box of a bean in a class diagram shows the fields of its class and what
  they refer to. Before, it was empty.
- The links of an element say `(possible)` where what they stand for may run
  or not (`runs: possible`), as `writes (possible)`.

### Added

- The panel shows what lies behind the contracts that code requests or publishes to: the
  effects of the methods of the map that receive them, and of those behind these in turn, each
  with its contract and method, whether it is only possible and whether it happens later.
  Contracts that nothing in the map receives are named. An effect whose contract is received
  says `goes on`.
- A dataset says only of what is in a loop, or where an exception is caught, that it is
  possible for this reason, not of all that the function does.
- A dataset says of a write that it stays even if an exception follows, and no longer that
  it is only possible for this reason.
  It says so only where the exception may come after the write, not where it needs the call
  that writes to give no result (`if (result == null) throw …`).
- Diagrams say "possible" of a write in a transaction that only reads or may be rolled
  back, and the panel says why.
- The sequence diagram follows a request or message that leaves the map into
  the maps that take it, as the activity does: a `ref` frame per map with that
  map's flow inside, an `alt` where one of several maps answers, a `par` where
  each of several gets a message, in no fixed order. The calls of the web map
  name the contracts of a request that nothing in the map handles.
- A `ref` frame of a sequence diagram opens as deep as one zooms: once its flow
  fills the screen, the camera enters it as it enters a node of an activity, and
  the link (`in=`) keeps it. Before, frames inside frames showed only three deep.
- A box marks with `!` that the analysis has notes on what it shows, and the panel
  lists them under `Notes of the analysis`. An activity shows `not known` among the
  effects of a call, and a sequence a note, where the map may miss something.
- Diagrams, lists and the panel mark a table that only SQL in the code names and nothing in the map defines:
  `invoice (known only from SQL)`.
- The panel of a contract lists where it goes on in the user's other maps
  and where it comes from there, with links that open those maps at it.
- Flows go on into the web maps of the user's other maps: a call that leaves
  the map by a contract that another map offers opens that map's activity,
  and from there the next map's. A request that several maps offer is a
  decision (`one of:`), a message that several hear a fork (`each of:`). The
  page's title names the maps and activities on the way; the panel names code
  of another map and links to it there. `uml/across.json` lists what offers
  each contract, for `sdmap` to link the web maps.
- The links and diagrams of an element say of a write that the framework makes
  later: `writes (at the end of the transaction)`.
- The data model of a table has all tables that it leads to by foreign keys, up
  to 400. It opens with the 30 nearest, and a click on "Show N more tables" shows
  the others: before, they were left out without a word.
- A class diagram opens with its 60 nearest classes and shows all of them
  after a click on "Show N more classes", which gives their right number: before,
  the others could not be shown, and the note counted only some of them. "Used in"
  lists every structure that a class is in.
- The panel of a table lists what the entries do to its records and how they
  change a field such as a status, and the panel of an entry what it runs
  after.
- All lists of the panel work alike: one field at its top filters them all,
  also what is folded away, and each heading counts its entries. Up to 50
  entries stand open; more are folded into groups by class or, for links, by
  kind and class. The panel shows all links and similar structures, no longer
  only the first 200 and 50.

- A sequence shows code that a method runs in parallel as a frame `par` with
  a part for each task and for what the method does meanwhile, and says
  where the method waits for it.
- An activity forks where a method starts code that runs in parallel: each task
  is a branch that opens like the step it was. The branches join where the
  method waits for them, and one that nobody waits for ends in a flow final.
  Starts that a graph cannot show so, such as those in a loop, say `(in
  parallel)` or `several at once`.

- An activity draws the frame of an aspect round each call that it
  intercepts: also of a class that is no Spring component, such as one that
  a `@Bean` method makes, and of a lambda. Before, such a call was part of an
  internal step and only the tables of the aspect showed.
- A sequence draws these frames, too: round such a call, which it left out
  before, round each alternative of a dispatched call, and round a call of a
  method without code, such as of a repository.

- An activity shows what an aspect does before and after the call that it
  intercepts, as steps in its frame: `before proceed()` and `after
  proceed()`, each with its own effects and opening the aspect's activity.
  The call shows only what the method does itself.

- The title of an activity says when the analysis cut it:
  `act run() (incomplete)`.

- An activity names the code that a collection keeps and
  `tasks.forEach(Runnable::run)` may run, with what it causes, at the step
  of the loop: `Task::run (possible)`.

- An activity shows a `finally` block, and the `close()` of `try (…)`, once,
  with a way on for each way in: `next`, `return` and `exception`.

- The details of a data type of a JSON schema (attribute `json_schema`):
  its file, kind and fields with their types. A field's type keeps a
  constant such as `"1.0"` whole; only qualified names are shortened.

- The details of a unit show fields without a type, such as those of an
  Elixir struct, by their names (`id, type, key`).

- The details of a command of a command line show its program, words and
  options.

- The activity of a method shows what an object does that the code hands
  to code outside the map: behind `executor.execute(new Task())` stands
  the step `Task::run (possible)` with what it causes.
- A constructor of the application that causes something (reads, writes,
  sends, or calls that do) is a call that opens it, like any other call.
- A method reference handed to a call (`ports.forEach(Port::run)`,
  `executor.execute(this::load)`) opens the method that runs; several
  methods that can run are named with what they cause together. A
  parameter of a lambda is followed to the object it stands for
  (`ports.forEach(port -> port.run())`).
- A call that runs a method chosen at run time (`Method.invoke`,
  `MethodHandle.invoke`) ends with "⊣ target unknown" instead of standing
  there like a call that causes nothing.
- The details of a library show its licenses.
- The links in the details show the scope of a dependency, whether it is
  optional and the Maven profiles it needs.
- The details of an artifact show the module of the Maven project it is and
  the Maven profiles it can be built with.
- A source with parts, such as a Maven project, is one entry in the list of
  sources, with the number of its parts. Its tooltip names them all.
- A return of an Erlang or Elixir function says what it returns, in the
  notation of its conditions: `return read(…)`, `return Path.expand(…)`,
  `return arg1`, `return :ok`, `return {:ok, from_doc(…)}`.

- A module of an OTP release with the behaviour of an OTP process or
  one of the release, such as an analyzer of SDMap, shows as a component
  with its public functions as behaviours, framed by its behaviour
  ("Analyzers", "Gen servers"), as a Spring bean does.

- Activities show a call in Erlang or Elixir on a module known only at
  run time (`module.analyze(input)`) as the call of the callback that it
  is paired with by name, marked "(heuristic)", or as `?.type/0()` where
  no callback matches.
- Activities draw a `receive` of Erlang and Elixir as UML's accept event
  action and a `send` as a send signal action, and name the error on a
  `throw` that the compiler adds (`FunctionClauseError`, `MatchError`, …).
- Zooming into nodes or relationships of a graph database shows its data
  model: on the left the nodes and relationships, on the right the classes
  stored in them. They have the shape of a table, and the panel lists
  their properties, a node's relationships and what a relationship joins.
- Activities show creating an object (a builder, Lombok's too, setters
  on a new object, a record or other constructor that stores its
  arguments, or a copy with `toBuilder()` or a `with` method) as a block
  "✎ Create <type>" with ports and a step per attribute, where the data flow of the
  control flow proves which value goes into which attribute. The calls
  that compute a value stand in its step, each opening its activity as
  anywhere else, getters included; a call that feeds several attributes
  stands before them, with its result flowing into each. A routine that
  only sets part of the object it is given is one step, opening like any
  call, and a step that adds an element reads "attribute += value". A
  loop that only adds an element to one attribute each time stands whole
  in that attribute's step "attribute +=": its head, its body with the
  calls and conditions in it, the call that adds the element last (it
  opens its activity like any call), and the ways back to the head and
  out. The steps of the block are laid out and drawn as any activity.

- The activity of any method or function with a control flow opens from
  its class's or module's box: select it and choose **Show activity** in the
  panel. It opens beside the box, also for code that no bean reaches and
  for maps without Spring, and the address keeps it open
  (`&activity=open`). See [Writing plugins](../../docs/plugins.md).
- A method reference in a stream or Reactor pipeline (`map(prices::reprice)`)
  opens the method it names, like a lambda its body, and its step names
  the calls in it; reading the object of the reference no longer splits
  the pipeline in two.
- A lambda or method reference handed to any call folded into an internal
  step is a chip on that call (`retry(λ:14)`, `thenApply(ItemRepository::save)`)
  instead of a node before it; one whose body makes a request stays a
  node, after the call.
- A collection's `forEach` and `removeIf` are a block like a stream. A
  stream that starts with `collect` names its element type, and
  `groupingBy` gives `Map<key type, …>`.
- Creating an anonymous class of the application is a step that opens the
  methods it declares (`new Runnable { run() }`).
- A loop over the elements of a collection, an iterator or an array is
  one node in the activity, "↻ for each Item i in items", instead of the
  calls of `iterator()`, `hasNext()` and `next()` and two decisions.
- The output reports its progress through `progress` in its input, for
  the progress bar of `sdmap run`: over the seven steps of preparing its
  files, then over the files as it makes each; its files do not depend
  on it.
- The sequence shows a dispatched call as the activity does, at each
  place that makes it: one `alt` per call, with the same targets (from
  `SdmapUml.Dispatch`) and the same names of their classes
  (`Outer.NestedStrategy`, `Op.ADD`, `λ:10` for a lambda of the caller's
  class, which is a row of its own); a call with only one target is a
  call of it, on the lifeline of the class or bean that runs it, also
  where that class inherits the method.
- Zooming into a call of a method on an object of a class below the
  method's own shows what the method runs for that class: an activity of
  the method for the class (key `method@class` in the file of the
  method), and in the sequence its calls for the class (`calls_on` of
  the method's element), where a call on `this` reaches other methods
  there, such as `AuditReport.header()` inside `Report.render()`.
- A request made in a lambda shows in the sequence, as an arrow to its
  handler with a `ref` and a reply, as one made by the method itself; in
  the activity the lambda is a node of its own, named after its request
  (`λ: Warehouse/Reserve → WarehouseEndpoint.reserve(…)`), instead of a
  chip on the call it is handed to.
- The sequence shows a call that makes a request or publishes at its
  place: an arrow, labelled with technology, contract and the messages it
  sends, to the lifeline of each handler, with a `ref` to the handler's
  sequence and a dashed reply with the messages it receives; a note where
  the map has no handler. Getters and setters of a message stay on the
  caller's lifeline, and each step that prepares a message is shown.
- A call that makes a request or publishes is an action of its own in the
  activity, "contract → handler", that opens the handler's activity, with
  a branch per handler where several may handle it and "no provider in
  the map" where none does. It splits internal and prepare steps, a stub
  or client field read on its line is its input, and its messages are
  drawn from the call's side (sent message in, received message out).
- Activities frame the effect of a call that leaves code with what it
  passes there: what intercepts the client it goes through, such as a
  gRPC channel's client interceptor, then what intercepts the contract
  with `side: "out"` (`aspects.effects` of an activity).
- A table that a query reaches only through joins of associations is
  shown as a join of its root's table in the effects of an activity
  step, where that table is shown too: one effect such as "PRODUCT"
  with "sql · +16 joins" instead of one per table. Zooming in shows the
  root table's data model as before. A table that is not joined from a
  table shown, or that the query also names, stays an effect of its own.
- The "Read by" list of a table says for each read how it reaches the
  table: "direct", "via Product.availabilities.prices" (the joins), or
  both, from the link attributes `via` and `named`.
- What a callback that a framework provides writes, such as Envers'
  `REVINFO`, counts as an effect of the call that runs it; what it writes
  for some entities alone (`entities`) only where it runs for them.

- A call of a method that reads or writes through the life of entity
  objects (such as `OrderRepository.save`) has a green frame in
  activities and sequences: "Callbacks · Order · persist, update", with
  the callbacks before the call under its label and those after it at
  its bottom. What the callbacks write counts as an effect of the call.

- The methods of one interceptor class that intercept the same place
  alike (such as `preHandle` and `afterCompletion`) are one frame, named
  after the class, with each method's phase.
- In a table's data model, a click on a column, a field or a derived
  property highlights the members that stand for the same data: the
  column, the field that maps to it and the properties derived from it.
  Structure files of data models hold them as `chains`.
- A call in an activity to an operation that a method of the map serves
  shows that method's parameters in its body, when they refer to
  classes of the map, like a message or a table shows its structure (a
  badge, then ghosts, then the classes as one zooms in).
- Cross-cutting behaviour (the specification's `intercepts` links) is
  drawn as dashed frames, outermost first: purple for code of the
  application, orange for an interceptor that a framework provides, each
  labelled with what runs, its phase and its settings. In an activity
  they go round the whole activity of a method they intercept (or of the
  entry it serves) and round each call of it; in a sequence diagram
  round the whole flow and round the `ref` frame of the call.
  Maps without `intercepts` links are written as before.
- Zooming into a table (in an activity or any diagram that shows
  tables) shows its data model: the tables it reaches through foreign
  keys beside the entities that map to them and the projections derived
  from them, with `maps` and `«derive»` lines between them.
- The UML view hints at what a box holds two zoom steps before it shows:
  the boxes of its inner diagram, or the behaviours and contracts of a
  bean, appear as light shapes without text, lines or ports, so a large
  box is no longer empty while one zooms towards its contents.
- A click on a line between two boxes (in a component, package or class
  diagram), on its label, its arrow head or the ports at its ends selects
  the line: it is drawn highlighted, and the panel names its kind and its
  two ends, each a jump to its box. Thin lines have a wider invisible
  target, so they are easy to hit.
- A browser test clicks every kind of drawn shape at Fit and at several
  zoom levels of all test maps and checks that each click selects
  something, and a line the line itself.
- An aspect at a place within a method (a call, a read or write of a field,
  the creation of an object, an exception handler) has its frame round that
  step in the activity and in the sequence. The step stands alone, no longer
  as part of an internal step, also where it calls a library or reads a
  field.

### Changed

- The effects of entries and calls, the uses of components and the origin of data leave out what
  a method does not do for the constants that a call gives it. The diagrams of the method itself
  still show all its ways.
- Writing the web map again after a change makes only the activities that the change
  affects. The files are the same as those of a whole rendering. The cache gets larger,
  for the 23,000 elements of H2 by 28 MB.
- The label of a line in a structure diagram lies at the middle of the whole straight part
  of the line, where that is clear, not close to one of its boxes.
- The panel of a table puts more than 5 lines of `accesses` or `values of <field>` that
  differ only in the entry together: one line that says how many entries there are and
  unfolds to them. The filter finds each entry and leaves out the others.
- Writing the web map takes less time and memory where many methods reach many effects.
- An answer with an error (`sendError`, `ResponseEntity.notFound()`) counts as an error:
  a dataset says what surely happens without one, and what stays although one follows.
- What the analyzer is not sure of says "(possible)", no longer "(heuristic)", in the lists
  as in the diagrams.
- The web map is written with less memory and a little faster: each process gets less data,
  and a contract beside many boxes and the labels of methods are made once. The files stay
  the same.
- The web map is written a little faster: the calls that depend on the class of an
  object are made on all cores, and the largest diagrams first. The files stay the same.
- "Notes of the analysis" in the side panel name all libraries with unknown effects in
  one line that unfolds to each place.
- Component diagrams and activities read what the methods reach from one computation;
  each made its own before. The files stay the same.
- What runs at a call beside its flow, in an activity or a sequence, stands in lines
  instead of one long text: the event once (`also possible on persist:`), and below it
  a line for each. A sequence no longer cuts it.
- The web map is written faster, and the files of the activities are much smaller:
  steps and effects that several calls lead to are in a file once, a data model no
  longer works out again what each of its tables adds, and links and data
  structures are made beside the diagrams.
- A change to the code changes only the files of the web map that show it. The
  numbers by which the files name elements, data structures and classes come from
  their ids. Before, they were places in lists, and a new method changed most of
  the files.
- What the behaviours of a bean use ("Uses & effects") lies in a frame for each set
  of behaviours that use the same, named after them, with one line into it
  instead of one to each contract. The frames start at the top and have up to three
  contracts side by side. Before, one column began at half the height of the
  behaviours and left the room above it empty.
- Activities and sequences show what intercepts a method alike, instead of as
  dashed frames in frames: code whose flow the map knows as a step where it
  runs, code round a call as a bracket beside it, anything else as a text at
  the call, such as `also: Transactions`. A step opens the flow of its code, also
  the validation of an object, and has its tables, calls and messages beside it.
  Where nothing says in which order they run, the text says `order not known among 2`.
- Sequences show the tables, calls and messages that a row leads to beside
  it, in the shapes of the activity. Before, only activities did.
- The callbacks of entity objects are steps with their events (`on persist`),
  also where the call that runs them is in the method itself or on a repository
  without code in the map. Before, some of them were in neither diagram.
- The web map of a large application takes less time to build: what the methods
  call and do is found while the diagrams are made.
- The validation of an object behind `@Valid` is one frame, `Validation of Order`,
  that opens to its checks and to the objects in it, instead of a frame for each
  check at each method.
- Building the web map of a very large application takes less memory: the
  processes that make its files no longer get the diagrams inside a diagram.
- The page finds the classes of a class diagram, and where a class is used,
  itself when it needs them. The build wrote both for each method, which took
  much of its time for a large application and made its web map larger.
- The web map of a very large application takes less memory and time to build:
  one with 252,421 elements no longer needs more than 16 GB. The files are the
  same.

- Zooming in on class diagrams is smoother: only the classes, members and lines
  near the screen are drawn.
- Class diagrams and data models name their classes by numbers, and each class
  is written once: 256 diagrams or classes share a file (`uml/s`, `uml/k`), and
  the page puts a diagram together when it draws it. The diagrams look the
  same. Those of Shopizer take 1.6 MB in 16 files instead of 29 MB in 3,101,
  and its map is half the size.

- The data flow of a table, file, topic or message lists every entry it is
  reached from, as `sdmap query impact` does. The search no longer stops 12
  calls up and after 50 entries, and it goes on from an event, a message or a
  call to the code that sends it. A chain says which of its steps are only
  possible. More than 20,000 entries of one element are cut, with a note.
- "Served by" and "Consumed by" list a method with the contract itself as its
  entry, not with what else sets the method off.
- Activity and sequence diagrams draw a request whose answer the method does not
  wait for beside its next steps.
- The web map is written in about half of the time: class names are shortened
  faster, each class of the class diagrams is prepared once, and the
  processes that make the files no longer copy the whole map. Its files stay
  the same.
- The page lays out class diagrams and data models when it needs them, in a
  thread of its own, instead of the build. They look the same. A build of
  Shopizer writes its outputs in a fifth of the time, and the map is a
  quarter smaller. A diagram takes a few milliseconds, one of the largest
  about 30.

### Removed

- The tile view (the map as nested tiles, drawn with Leaflet) and with it
  the switch between views in the header, `data.js` and the bundled
  Leaflet 1.9.4: the UML view shows everything it showed.
- The views of the UML view and the levels of its boxes: the page shows
  the augmented view only, where an abstraction (such as a Spring bean)
  stands in place of the code it represents and code shows only where
  nothing represents it. Gone are the view selector, the `uml/v/<view>/`
  files, the `spring | java` levels of beans, the `fields | similar ≈ |
  family` levels of structures with their toolbar switch and preview
  cards, and the `view=`, `levels=` and `boxes=` parts of the link. The
  panel still lists structures with the same data. Searching for a
  represented class finds its bean.

### Fixed

- The web map is written again for an application whose code creates or
  calls something that is intercepted, such as a gRPC service with an
  interceptor: `new GreeterImpl()` stopped the whole output.
- The labels of the lines in a class diagram and a data model no longer lie
  under a box or over each other: where the end of its line is taken, a label
  stands on the other side of the line or further along it, and avoids other
  lines where it can. A class has more room to its right where the label of a
  line to itself needs it.
- An activity and a sequence show an application event at the call that
  publishes it, also where other calls stand on the same line, and behind a
  method of the application that publishes it (`outbox.publish(new
  Shipped())`). Before, the event stood too early or only on the method.
- A listener with a condition is shown as `(possible)`.
- An activity shows where a `close()` of `try (…)` leads that fails after an
  exception, leaves out steps that never run also where they follow each
  other, and keeps the order in which Java looks for a `catch`.
- Activities and sequences mark the code that may get a request or a message
  as `(possible)`, such as a listener with `@Profile`, unless the call is
  marked as heuristic already.
- Zooming no longer stutters over an activity with many frames of aspects
  inside each other.
- Zooming in Firefox hardly stutters any more, also without a graphics card:
  it worked out every line of the drawing anew for each frame, and painted
  borders, frames of aspects and invisible lines as many large pictures.
- An activity shows a call before or after a `try` block outside of the block.
  Before, it was part of the same internal step as the calls in the block, as
  if the `catch` caught its exceptions, too.
- A loop of calls that only an exception leads to, such as an endless loop in
  a `catch`, no longer ends the output with an error.
- The data flow of a table, file, topic, call or message names the entries
  that set off an aspect, a filter, an interceptor of a client or a callback
  which reads or writes it. It said "no entry in the map".
- The data flow of a table, topic, call or message names an entry also where
  its shortest way there does not serve it, but a longer one does. Before,
  the entry was missing. It says that some are left out only where an entry
  is, and no longer takes time that grows with the square of the
  application where many methods share callers.
- A class whose name ends with `$`, such as the object of a Scala class, is
  named `Order$`, not `Order.`, as in the search.
- The guards of an activity, such as `[true]`, stand where nothing covers them,
  inside the frame.
  Ways of a condition that lead to the same step are one edge with all their
  guards: `[case 1, case 2]`.
- The edges of an activity no longer run through steps they do not belong
  to: `[done]` of a loop, the way back to its head, and the end of a branch
  go round what stands in their way.
- An activity shows the tasks of a pool in `try (var pool = …)` as branches, which
  join where the pool closes.
- What stands beside the first step of a loop or a branch in an activity no
  longer covers the head of the loop or the condition.
- An activity opens again where a condition ends at the point where the handling
  of its exceptions begins, such as `if (c != null) { c.close(); }` in a `try`.
- Activities and sequences: a call passes a proxy if it is made on an
  injected object, also in the same class (`self.save()`), and not on
  `this` or on an object made with `new`, also where a super class or an
  inner class makes the call. Code that some calls pass and others do
  not is marked as possible.
- The activity of an entry shows the effects behind a method that several
  entries share, also where an aspect intercepts what that method calls.
- An activity shows a lambda where the method calls it, not where the code
  makes it, and one that nothing in the method is known to run as
  "(possible)". The operators of a stream stand where the stream is read.
- Where several applications of a map have an event of one class, each
  shows its own: the event has a page, the search finds both, its details
  list its own publishers and listeners, and its effect in an activity
  leads to it. A bean of one application showed the event of the other.
  A behaviour of one application shows only what code of a shared JAR
  uses of that application.

- The flow of a method of an application that calls code which several
  applications of the map share (a JAR in each of them) shows at that
  call only the effects of its own application, as the queries and the
  sequence diagrams do (rule 9 of following a chain in the
  specification): the endpoint of one application no longer shows the
  event of the other one beside its own. The flow of a method of the
  shared code itself still shows what it does in each application.

- The effects shown at a call (and behind a lambda or a pipeline stage)
  follow a dispatched call to the methods that its activity shows as
  branches, not to every implementation in the map: a call on a field
  that holds one bean no longer lists what the other beans of the type
  write.

- An edge that a branch of an activity routes round its body no longer
  runs out of the activity's frame.
- A routed edge of an activity no longer climbs out in steps: it goes
  across to its outer lane once, then down.
- A way of a nested branch that goes on outside it no longer ends in an
  arrow where the flow simply continues.
- Guards of a decision whose edges leave on the same side (three or more
  ways, such as a `case` over atoms) no longer stand on top of each
  other at the decision: those stand where their edges end.
- Creating an anonymous class no longer searches all elements of the map
  for the methods it declares: they are gathered once per output. On a
  map with many anonymous classes this took about half of the time of
  writing the web map.
- The note under a step with a method reference reads
  `PriceClient.reprice(Item)`, no longer `PriceClient.reprice(Item)()`.
- The output no longer aborts the VM (`literal_alloc: Cannot allocate`)
  on a large map: what its parallel steps read is shared as a persistent
  term only if it fits into the VM's literal area; else the steps run one
  after another.

- Firefox no longer runs out of memory and closes the page when zooming
  deep into nested diagrams. Text whose letters are taller than the
  screen is hidden, and every shape of the diagrams (lines, ports,
  contracts, circles and symbols too) is cut to the drawn area or left
  out when it is far larger than the screen. Tests check that the
  diagrams draw nothing past the drawing gate and that no shape grows
  beyond nine times the screen.
- The map no longer stalls for seconds while zooming in and out of deep
  diagrams on computers without a graphics card. Frames, regions, nodes,
  steps and lifelines far larger than the screen are cut to the drawn
  area, with their dashes kept in place; before, the browser painted
  them whole, up to millions of pixels wide. "Drawing rules" in the
  README says how new shapes keep it so.
- Dragging the map keeps what it grabbed under the mouse. Deep in an
  activity, a drag that left or entered an opened node, or a turn of the
  wheel during a drag, made the map jump far away, often to where
  nothing is drawn.
- An activity shows the same gRPC method in several namespaces as one
  effect, not once per namespace.
- Generated gRPC code (a setup component of kind `descriptors`) is no bean:
  a call of it, such as `PricingGrpc.newBlockingStub(channel)`, stays an
  internal step of the activity and no lifeline of the sequence.
- The search no longer lists the nested classes and members of generated
  code (`uml/search.js` has them as `unlisted`); the generated classes
  themselves are still found and lead to their setup box.
- The links of an element in the panel go to the gRPC method that the map
  shows for the same method in several namespaces, once, instead of
  leaving out a link to a namespace that the map does not show.

- A click on a line between a behaviour and a contract selects the
  contract, and on the port or bus of a behaviour the behaviour, instead
  of the bean around them; a click on a line from a part's port to a
  bean selects that bean.
- A click on the border of a box drawn as an outline selects that box,
  not the box around it.
- What a click selects is always marked: a contract beside a bean (its
  shape and its lines to the behaviours that use it, which stay in full
  while the others fade), the line from a part's port to a bean, the ports
  at the ends of a line between parts, and a
  lifeline of a sequence diagram (which selects its bean) are drawn
  highlighted like a selected box.
- The frame of code that intercepts names what intercepts that code itself,
  such as an aspect on an `@ExceptionHandler` method, and has its steps and
  effects. They were missing.
- An activity and a sequence show what follows a call that an aspect keeps
  from returning, or whose exception it catches, as it runs: not at all,
  always, or as `(possible)`.

### Changed

- Building the activities of an application with many effects and methods
  takes less time. The files stay the same.
- When only the snapshots of the sources are new, a build writes only
  `uml/map.js` again, the file that names them.
- The time to prepare an activity grows linearly with the fields that a method
  reads and writes, no longer with their square or cube.
- The frame of an aspect on an inherited method is there only for calls on
  objects it holds for, as possible where their class is not known, and
  names these classes (`on objects of …`).
- A sequence diagram shows what an aspect calls before and after it goes
  on to the call it intercepts, in the frame of the aspect. The sequence
  of `@Around` advice itself shows the methods that run where it goes on:
  the first eight, and how many more there are.

- The effects of an activity include those of the aspects round it, and
  those of a call in an internal step the ones of the aspects round it.
- In the activity of `@Around` advice, `proceed()` names and opens the
  methods that run there: the first eight, and how many more there are.

- A call that the code round it does not always let run is marked
  `(possible)` or `(never runs)` in activities and sequences; one that never
  runs has no effects.

- An activity shows a lambda that nothing can run as a step that
  opens nothing, no longer as `(possible)`.
- An activity of a method behind an entry shows of each call the effects
  that it has for that entry (attribute `calls` of its link): `orders()`
  with `send(new CsvPort())` no longer shows what `send(new PdfPort())`
  writes for another endpoint. "Served by" and the producers and consumers
  of a contract follow a dispatched call only to the methods that it
  reaches.

- Activities write returned values and references to functions as the map
  says (`text`), so a new language needs no change of the web map. A map
  of Erlang or Elixir code of an earlier version shows general texts until
  it is built again.
- Activities draw tables and the messages of requests by the attributes of
  the map, no longer by the technologies SQL, Neo4j and gRPC.
- The details of an element show every attribute that an analyzer gives
  it, such as the stereotypes and behaviours of a GenServer, the class of
  a Spring event or the key that a topic comes from, but those that the
  specification marks as internal. They no longer come from a fixed list.
- Activities tell constructors and lambda bodies by the attributes of the
  map, no longer by their names in Java. A map of an earlier version shows
  a call of a constructor outside the map by its name until it is built
  again.
- Activities read what a language writes as several nodes from the
  attribute `steps`, and the call that gets a lambda from the data flow,
  instead of rules for Java. Lambdas in Erlang and Elixir now stand at
  the call that gets them (`Enum.map/2(λ:12)`, `Enum.map/2(&Rows.row/1)`)
  instead of as a step before it. In Java, a null check that `javac` adds
  no longer shows, and a lambda is not shown at a call that does not get
  it.
- A block "Create <type>" is drawn from the step `creation` that the
  analyzer marks, in any language. It no longer ends where the code reads
  a field between two setters, and an attribute whose value is a lambda
  is a step of it too.
- A pipeline is drawn from the step `chain` that the analyzer marks, in any
  language. It holds only the operators of one chain and their arguments:
  two chains in a row are two pipelines, and a call before a chain, or one
  whose lambda makes its elements (`Mono.fromSupplier(…)`), stays a step
  before it. More pipelines name the type of their elements, and a call of
  the application that makes an argument is a chip that opens it.
- A dispatched call on a field that holds injected beans branches only
  to the beans that Spring puts there, as the `injects` link names them
  (`points`): the primary or qualified one instead of every
  implementation, the class a `@Bean` method or `FactoryBean` returns,
  a lambda that is a bean. This also holds where the field is one of a
  super class, read through a getter or a variable, or taken from a
  list, map or provider.
- A field that an activity reads is an input of the call made on it, read
  from the data flow in any language, instead of the next call on the same
  line whose class is the field's type. An object that code only reads a
  value from by a getter no longer shows next to that value.
- The activities of the methods of classes that no bean represents, such
  as all functions of an OTP release, are built on all schedulers, as
  those of beans are: the same files, faster.
- The panel's lists of links name the class or module of each method or
  function they lead to, so that the functions that implement one
  callback, or methods of one name, can be told apart.
- A branch of an activity that ends (in an error, a return or the end)
  stands beside the decision, and the way on goes straight down instead
  of round it and on from below its end.
- Activities are easier to read, for every technology: each `return` is
  an end of its own with the value it returns where the data flow proves
  it (`return total`), so branches that return apart no longer merge into
  one line; the guards of a decision stand where its edges leave it, not
  over the node they lead to; a loop's way back enters the side of its
  head; and a branch that only changes local variables is a step
  "update i, total" instead of vanishing.

- Activities lay out a loop over elements as a whole wherever it stands:
  its head, below it to the right its body in a column, the ways back to
  the head in a lane right of the body into the head's side, and
  "[done]" down on the left and below the body to the middle, instead of
  lanes round the whole activity. A condition whose branch only adds
  steps (an `if` without `else`) stands above its branch, with the way
  past it on the left; both meet below the branch. Layers of activities
  are closer together. Pipelines have the ports of a block like the
  blocks that create objects, and an arrow ends on a port, not under it;
  internal steps have no ports.
- Addresses of selected code elements name the new types, such as
  `#element=unit:com.example.Owner`. The panel names a unit or a function
  by its kind in its language, such as `method` or `class`.

- The activities of the beans, the layouts of data structures and the
  files of the UML view are made on all schedulers, from data shared as a
  persistent term instead of copied into each task; the files are the
  same.
- The page, scripts and style that the output copies into every web map
  carry the SDMap Output Exception (`AGPL-3.0-only WITH
  AdditionRef-SDMap-output-exception`): as part of an output, they may be
  conveyed under terms of your choice, so a web map belongs to whoever
  generated it.
- Renamed the Mix application `sdm_webmap` to `sdmap_webmap` and its modules from
  `SdmWebmap` to `SdmapWebmap`.

- A dispatched call in an activity has a branch for each class that its
  object may be of, named after the class (`Outer.Inner`, `Op.ADD` for an
  enum constant's body), running the method the class declares or
  inherits (`SdmapUml.Dispatch`). Abstract classes and interfaces have no
  branch; a call on a field that gets beans injected branches only to
  beans, without lambdas, and one on a field with type arguments only to
  classes with those. A single target is called directly and named after
  its bean or class, also where it inherits the method. A bean that
  inherits the method from a class that is no bean is an action of the
  bean that zooms into that method's activity.

- gRPC messages show only where a message is handed over: at the action
  of the gRPC call itself, in place of the contract (the request in on
  its left, the response out on its right), and on the frame of the
  handler that serves it. Every other activity (of a method, a lambda or
  anything else) shows the contract alone: on its frame, at a call of
  code that makes the gRPC call further in, and at a lambda or internal
  step around it. Messages of other technologies are unchanged.
- A data structure in the body of its shape (a message, a table, a call)
  grows with its proportions up to 9 lines high, and shows its classes
  by name once it is 240 px wide on screen, instead of a badge until its
  members read. Members, line labels and a data model's `maps` lines
  show once the members read. Structures no longer show as ghosts.

- Frames of cross-cutting behaviour are sorted from the outside in by
  `stage`, then `order`, as `SdmapSdk.Aspect.Index.outside_in/1` sorts them,
  so a servlet filter is outside a handler interceptor.
- Each structure (data model, class diagram of a data type or of a
  method's parameters) is laid out once per build, however many files
  of activities show it; builds of large maps are much faster.
- Structures show their lines as `sdmap_uml` now routes them, around the
  boxes; an association that runs both ways is one line without arrow
  heads.
- Activity frames of cross-cutting behaviour follow `SdmapSdk.Aspect.Index`:
  a link to a package or artifact with a `scope` frames only the methods
  of the classes in that scope.
- A message or event beside a bean shows the class diagram of what it
  carries in the body of its shape, as activities and tables do (a badge,
  then ghosts, then the classes as one zooms in), in place of a flat list
  of its fields. The structure comes from a file of its own (`uml/s/`),
  loaded once the contract's text shows.
- A data structure inside a shape (a message's in its envelope, a
  table's data model in its cylinder or its box, a method's in its frame
  under a call) is drawn the same way everywhere: the shape keeps its
  width and grows by at most about two lines, the structure fits into
  that body at no more than half the size of the text around it, and,
  as one zooms in, a badge with its number of classes gives way to the
  classes as ghosts and then to the readable structure. A table or an
  envelope no longer grows to the size of its structure, and its name no
  longer lies across it.
- In a component, the supporting parts (such as Code or Templates) are
  drawn with the balls, sockets and lines of their edges, as the other
  parts are; their panel lists the same incoming and outgoing
  connections the diagram shows, the lines to and from the part
  included.
- Events that are published or listened to no longer have boxes of
  their own in the package **Events**.
- What the UML view shows at which zoom level is decided in one place,
  `assets/uml-lod.js`, from one table of thresholds; the lines, texts,
  ports and shapes are drawn by one renderer each, in
  `assets/uml-draw.js`. A contract beside a bean has the same shape as in
  an activity (a channel is a pipe, records a stack of sheets, a folder a
  folder), hairlines carry no arrowheads, and the text of data
  structures turns to grey bars at the same size as all other text.

### Added

- **Pipelines in activities:** a chain of operators of a Java stream or
  a Reactor Mono or Flux is one node, a tube of steps one below the other,
  joined by object flow through object nodes that name the element type
  and how many there are (`Order [*]`, `Price [0..1]`, `Order [1]`). Each
  step says what it does in fixed words by its operator ("keep if",
  "transform with", "call and wait, up to 4 at once", "group into batches
  of 100", "on TimeoutException, instead"), with its lambda (`λ:52`) or
  method reference as a chip and the calls of the application in the
  lambda's body. Failing steps are red; a step that calls and waits shows
  what it receives ("receive Price") as an accept event. The node has one
  geometry at every zoom level: text too small to read is grey bars, and
  a lambda's body opens in the room its step keeps for it.
- **Callbacks:** a lambda handed straight to a call that is folded into
  an internal step (`TransactionTemplate.execute(λ:59)`) is a chip on
  that call instead of a node of its own; the step opens the lambda's
  body.
- A line for one event shows the event's class beside it, small, so
  that its fields read once one zooms in on the line; the event beside a
  bean shows them under its name.
- Events between the parts of a component are lines with a socket where
  they are emitted and a ball where they are consumed, drawn like the
  parts' other ports and with arrowheads of the same size. From afar all
  lines between two parts are one line; zooming in, they split by kind
  and then by event. The lines from their ends to the beans appear once
  the beans can be read.
- An activity started by files arriving in a folder shows that folder
  with the patterns of its files on the left of its frame, as an accept
  event action (`/exchange/invoices/ *.xml`).
- A folder that code reads or writes is drawn as a folder, not as a
  sheet.
- The tile view has an area **Files** with the files, folders and file
  triggers of an artifact.

### Changed

- The names of parts and beans are centred and show more text when the
  box is wide enough.
- The tile view's area of resource files is called **Resources** (was
  **Files**); files and file triggers are no longer in the areas
  **Database** and **Jobs**.

- The ports of a large component grow with it: their labels are drawn
  at the port's `scale`, so they stay readable when the component is
  zoomed out to show it whole.

- **A bean's level opens at once:** its ports, the contracts beside it
  ("Triggers", "Uses & effects") and its behaviours, wired to them, show
  together once the bean's text is 8 px large. The behaviours waited for
  14 px, so there was a zoom with the contracts but no methods.

- **Many contracts on a bus:** a behaviour with more than six contracts on
  one side, or more than its height holds ports for, takes them in
  through one port; their lines meet on a bus beside it, which leads into
  the port with their number. A method that listens on 24 topics had 24
  ports, far beyond its box. A behaviour's port has a fourth field 1 when
  it is the bus's.

- **The database card is a class diagram** of its tables, with their
  columns, types and primary keys, readable with the card; it showed only
  a package. A dotted line, with no arrow, leads from each port's name to
  its card.

### Fixed

- A component's delegations start and end at the edge of its ports'
  squares, as a part's lines do; an arrow ran into the square of a
  required port, and the line of a provided one started in its middle.

### Added

- **Ports level by level:** every port has a square on its box's border,
  and each level of structure opens in turn as you zoom in. While a
  component's delegations are hairlines, they run on to the border of the
  part that uses the interface, which shows only its name; then the part
  gets its own ball or socket and shows its beans, with a line from its
  port to each bean behind it, ending at the bean's border; once the
  bean's text is 8 px large, the bean has its own port, the part's line
  ends at its ball or socket, and lines inside the bean lead from that
  port to the contracts beside it. Its methods, wired to the contracts,
  follow at 14 px. A bean's port has
  `bean: 1`; a part's feed has the end at its ball or socket as a fifth
  field, and a bean has its own `feeds`.

- **Lines from a part's ports to its beans:** zoomed into a part of a
  component, a line leads from each of its ports to the contracts beside
  its beans that the interface lists: a hairline while the beans' names
  are too small to read, then a full line, with the arrow at the contract
  for what comes in and back at the port for a response and for what goes
  out. Nothing moves when they appear. A part box has `feeds`: [kind,
  back, element number, points].

- **Preview cards:** a box with the levels `similar ≈` or `family` shows
  the edges of cards behind it; selected, the cards lie beside it, one per
  level (fields, partners with `~ 0.83`, family with its findings: missing
  meanings and type drift), and a click on a card shows its level. Esc
  deselects the selected box.

- **Compare all and family in the box:** a class, table or message that
  the map's estimates name gets the levels `similar ≈` (a table of the
  structure and those that hold the same data, proven first, then
  estimated by value, with `~ 0.83` at each column and field pair) and
  `family` (the matrix of its family: a column per structure, a row per
  meaning), drawn smaller in the box's own rectangle; its own level is
  `fields`. The header and the toolbar switch them, as for beans.

- Zooming into a component opens its ports step by step: at Fit only
  the component's own balls and sockets, with no line into it; past Fit
  a port per row with its share of the entries ("15 of 23"), a port on
  each part that a delegation reaches and the delegations, first as
  hairlines, then at full strength. Nothing moves while zooming: each
  step only shows more. Text too small to read is drawn as grey bars.

- **Same data in the panel:** the panel of a class, a table or a message
  lists the structures that hold the same data, in two sections: "Same
  data, proven" (by `maps`, `copies` and `represents` links) and "Similar,
  estimated" (the map's inferences of kind `similar`, the highest value
  first, as `~ 0.83` with the field pairs, the selected structure's field
  first), each with a link to the structure. The element data of the UML
  view gets `similar`: [element number, value, field pairs].

- The UML view draws a component's parts in rows by layer, with
  delegation paths from its ports to the parts that use them. Secondary
  ports and paths of further users appear when zoomed in; until then the
  main port says "+n more". Interface cards lie outside the frame beside
  their ports. Events between parts of one artifact are purple arrows.

- **Triggers, uses and effects beside a bean:** left of a bean in the
  UML view the contracts that start its behaviours ("Triggers"), right of
  it everything else they use or bring about ("Uses & effects"), each
  once, by its shape and coloured by its category (data, control,
  configuration), with its technology, the number of behaviours that use
  it, and a line to a port of each behaviour: solid for what starts it,
  dashed for data and effects, dotted for what lies only deeper in its
  flow. A selected behaviour fades the contracts it does not use; a
  contract can be selected and, with a double click, visited. A bean box
  names the part it takes itself as `frame` and has `regions`; a
  behaviour item has its `ports` as an eighth field. A served operation
  that carries messages shows them on the left: the request with its
  fields, and right below it the response, whose line runs from the
  behaviour back to it; fields are grey bars until they can be read (a
  contract's `back` and `fields`).

- **Data structures as class diagrams:** zooming in shows the data
  structure passed at a place as one flat class diagram (every class
  once, with its fields, associations with role and multiplicity, enum
  constants and generalizations), laid out by
  `SdmapUml.Structure.Layout`. The envelope of a gRPC message in an
  activity holds the class diagram of the message; in a sequence diagram,
  a frame "Data structure of …" under the message of a call and in a
  `ref` frame holds the class diagram of the method's parameters and
  result. The files of activities (`uml/f/…`, `uml/c/…`) bring the
  structures their messages name as a third argument, and an effect of a
  message names the key of its structure as a sixth field. Those of
  methods are in files of their own (`uml/s/<hash>.js`), loaded when
  needed; a method's element names its file as `structure`.
- **Data flow of data elements:** a table, topic, call or message in an
  activity, and a class in a data structure, can be selected as a whole;
  a double click flies to its box. The details panel shows who produces
  and who consumes it (writes and reads, publishes and consumes, calls
  and serves, sends and receives), each with the entry it is reached
  from and the chain of calls from there, computed by
  `SdmapWebmap.Lineage`, and for a class the structures it is used in.
  Each such element has a file of its own (`uml/e/<number>.js`), listed
  in the map as `element_files`. An effect in an activity names the
  number of its element as a seventh field, a box of a structure as a
  tenth.
- A parameter or the result on the frame of an activity can be selected:
  the panel shows the method it belongs to, the entry it comes from or
  goes to (a path variable of the same name, by name only), and the
  class of its type with the structures it is used in; built-in types
  have no list of uses. A box of a structure lists the element number
  each of its associations ends at as an eleventh field.
- Sequence diagrams name a called method by its signature, with
  parameter names and result (`findById(id: long): Optional<Owner>`); a
  method's element has it as `label`.

- A lambda that implements the method of a dispatched call (an
  `implements` link with `lambda: true`) is a branch of its decision in
  the activity, named by its class and line (`ImportController λ:60`),
  and opens like any lambda.

- Activities mark where the map ends: a call of the application's own
  code that the map cannot follow is hatched and says why in red, after
  "⊣" (`not in the map`, `no code in the map`, `not followed`), as do a
  lambda whose body does not open and the branch of a dispatched call
  that nothing implements. A click on it explains the reason in the
  panel. Calls of libraries and the JDK stay unmarked.
- The details panel shows the attribute `grpc`.
- Zooming into the activities of the UML view goes on into the code of
  classes that are no beans (such as static utilities), down to where the
  application leaves itself by a contract. Their activities are in files
  of their own (`uml/c/`), one per class, loaded when needed; code there
  that calls a bean again shows an action of that bean.
- Activities show the effects of calls outside the application as inputs
  and outputs beside their nodes, in the shape of their kind (table,
  dataset, topic or queue, HTTP operation, file), also the effects that
  the call reaches further in, drawn light and marked "deeper".
- Calls that only prepare a message with its generated builder are one
  step "Prepare <message>" in activities, with the message (or, if no
  call builds it, its builder) as output, and in the sequences of
  behaviours.
- A call that requests a gRPC method shows the messages it carries as
  effects in the shape of an envelope: the request going out, the
  response coming in.
- The activity of a method that serves a gRPC method shows the messages
  on its frame: the request coming in, the response going out.

### Changed

- A bean with contracts beside it draws its frame around them, with its
  ports on the frame's sides; its contracts show once its text is 8 px
  large, its behaviours once it is 14 px large.

- The behaviours of a bean are its methods, one below the other at full
  size: the methods that offer an entry and its public operations, no
  longer a box per entry, whose endpoint or job is now a contract left of
  the bean. Those that use the same contracts lie next to each other.

- The calls of an internal step stand one below the other when the step
  opens, each as wide as the widest and its name broken into lines that
  fit, instead of side by side in one flat row, where long names made the
  row many screens wide and were cut with "…".

- Long names in activities and sequences are shown in full too: an
  action, object or parameter of an activity, the head of a lifeline and
  the name of a ref frame break a name too wide for them into lines and
  grow, instead of cutting it with "…". The heads of a sequence are as
  high as the longest name needs, and so are its rows where a ref frame
  needs more lines. Only text longer than 12 lines is still cut. The tag
  of an opened action shows its whole name.

- Long names in the UML view are shown in full: a class, interface,
  table or bean box breaks a name, attribute or operation too wide for it
  into lines and grows in height, instead of cutting it with "…". The
  name of a behaviour box goes on in more lines too (a seventh element of
  each item of `behaviours.items`), and its flow starts below them.

- A call of a method inherited from a library type ends the activity as
  "not in the map" where nothing in the map implements it, and is a
  decision between the implementations in the map where something does.

- The shapes of effects in activities are filled with a solid colour per
  kind (data petrol, messages amber, calls green, channels violet)
  instead of a pale, almost white one; effects further in are a lighter
  tint of the same colour.

- A call where the application leaves itself by a contract no longer
  names the contract in a line of its node ("→ owners (sql)"): the
  contract stands beside the node as an effect.

### Fixed

- **Jumps land at the highest abstraction:** a method that serves an
  entry of a bean (such as the handler of `GET /owners/{id}`) is found
  in the bean's box, where the entry's activity shows, instead of in the
  class one level further down. Search hits and links in the panel go
  there.
- A call of an abstract method that nothing in the map implements (such
  as a query method of a Spring Data repository, whose code Spring makes
  at run time, or a Feign client) is no longer a decision with the one
  branch "no implementation in the map", which hid the call and the
  tables or services it uses: it is a call like any other, with its
  effects, or a step where the map ends with "no code in the map". Edges
  no longer have a fourth field.
- A dispatched call that may reach only one method is a call of that
  method instead of a decision of one branch, which looked as if the
  flow ended there; a lambda that is the only implementation keeps its
  branch, which says where it is.
- A node of an activity is hatched as the end of the map only when the
  map ends at all of its calls, and such a node no longer opens. An
  internal step with a helper that opens was hatched as soon as one of
  its other calls ended the map, and a hatched step still opened a level
  with its calls.

- The box of the gRPC messages (and other data types) is compact, with
  the messages packed closely by file and name, instead of a wide strip
  with much empty space when the generated code links messages to each
  other; selecting a message shows those links (see `sdmap_uml`).

- Activities follow a dispatched call through a generic interface to the
  method that implements it, also in a bean (it ended at the bridge
  method, which the page does not show), and a method reference of an
  interface method to its implementations, as a call.
- The address names a selected element at once, also before the file
  with its data has loaded: a jump right after a click no longer stores
  a history entry without the selection, which then lost the room on
  reload.
- A link into a room of an activity without a selected element first
  flies to its behaviour box, so the page goes back into the room.
- Going back into a room waits for the files of the nodes on the way
  instead of giving up after a fixed number of quick tries.
- Zooming into an activity no longer stops at a call that shows an
  effect further in (such as a table, "deeper") but opened nothing:
  - a call of another bean's method that is no behaviour, such as a
    package-private or protected one, also from a class that is no bean,
    opens its activity, which is now in that bean's file;
  - a call of a method that leaves the application by a contract of its
    own and also calls further code of the application opens its
    activity; its own effects stay beside the node.
- A flight that starts deep inside an opened node (a double click, a
  search result or a link) lands where it flies to. When the browser
  skipped frames, it could end zoomed far into empty space.
- The UML view selects what a click is on at every zoom level:
  - the nodes of an activity, its steps and the messages of a sequence
    (before: the bean around them), and the whole box of a behaviour
    (before: only its name);
  - deep inside an activity, where only the opened nodes show (before:
    nothing was selected);
  - a member anywhere on its row of the box (before: the box, in the gaps
    between letters and lines, and in Firefox often the member above or
    below, whose taller emoji or CJK glyphs reached over the row);
  - after a redraw that reused an element of the picture for another
    part (before: a click could act on what the element was before, such
    as a port).
- A link into an activity opened deep inside it restores the element
  selected there, even if it lies elsewhere (before: the camera went to
  that element and not into the activity).
- Every lambda body of a bean's behaviour gets its activity, also when it
  leaves the application by a contract (such as a lambda that sends a
  Kafka message); the lambda node names the contracts.
- A method reference (`this::check`, `repo::save`, `String::trim`) is
  shown as a call of the method it names, an action that opens or a
  step, instead of a lambda without an activity.
- Exception handlers in activities: a handler stands below the nodes it
  protects, and its zigzag edge runs down to it like any other edge,
  instead of the handler at the top and the edge round the right of the
  whole. A protected region has one dashed outline round its nodes where
  no other node lies among them, wider round the regions it holds. The
  exceptions one handler catches in the same nodes (a multi-catch) are one
  region, named `A | B`, and stand above the handler, left of its edge.
- Activities are laid out without needless crossings and with more room:
  an exception's edge leaves its node on the side of its handler; back
  edges go round the side of their source, sorted so that they do not
  cross; neighbours in a layer swap places where that removes crossings;
  every edge turns at its own height in a gap, never on the outline of a
  region, and gaps grow with the outlines and turns in them. Nodes, gaps
  and lanes are wider, and the text of a node is centred.
- The UML view in Firefox no longer stays in its moving state after the
  camera rests, which ignored clicks on the picture until the next move.
- The UML view no longer stalls for seconds after a jump deep into a large
  component: frames more than 200 times as large as the drawn area (before:
  2000 times) are cut to it.
- The UML view no longer loses a box's name at some zoom levels: the
  small name label stays until the box's own text is fully shown, so a
  name once readable stays readable when zooming in further.

### Changed

- A click in the UML view only selects, and a double click goes there.
  A click on an action of an activity, on a message of a sequence or on a
  `ref` frame selects the method called and marks the node; a double
  click follows the call (before: a click did). A double click on a step
  of an activity that opens zooms into it. The hint in the details panel
  says so.

- Activities follow a call of an extension point (an interface method,
  or a method that other methods in the map override) to its
  implementations: the call becomes a decision named after the called
  method, with one branch per implementation, guarded by its class, each
  an action or step that opens like any other, also if it is only one.
  An abstract method that nothing in the map implements gets one branch
  guarded "no implementation in the map". A call of a method that nothing
  overrides stays a plain call.
- Sequences in behaviour boxes follow the same calls: an `alt` fragment
  named after the called method, with a `ref` per implementation on the
  lane of its bean, guarded by its class, or a row that says that the map
  has no implementation.
- `sdmap diagnose map` starts the browser without background throttling and
  input flood protection, and reports an input event that is not
  acknowledged within 15 s as a timeout of the run instead of waiting.
- The API area holds the `operation` elements that the map serves; Database
  and Jobs hold `dataset` and `trigger` elements. Details show the
  attributes `contract` and the technology attributes (`http`, `sql`,
  `schedule`, `kafka`, `amqp`, `jms`) instead of the former flat ones.

- The UML view is crisp at every zoom level once the camera rests. Text,
  name labels, ports, headers and inner diagrams no longer fade in and out
  over a range of zoom levels; each shows at full opacity from a fixed
  threshold on (text from 5.5 px, inner diagrams once their typical box is
  12 px wide and from 1.5 times the zoom of Fit). In Firefox the camera
  at rest is the SVG's `viewBox` instead of a transform, so that Firefox no
  longer keeps a scaled, blurred bitmap of the drawing.
- The UML view keeps its SVG elements between redraws and changes only
  what differs, instead of building the picture anew each time; the
  browser no longer lays out and paints all text again on every redraw,
  which caused single missed frames while zooming and jumping deep inside
  large diagrams. Fades are rounded to sixteenths so that small zoom steps
  change fewer elements. `SdmapWebmap.Fuzz` also reports redraws and frames
  slower than 20 ms (one missed frame at 60 Hz).
- The UML view shows Java packages and folders nested, with paths that
  hold nothing else merged into one box, and packs package grids and rows
  of boxes more densely (see `sdmap_uml`).
- Components (such as Spring beans) are left out of the map view for now;
  the classes they represent are shown in the code.

### Removed

- The sequence diagram in the details panel of the UML view, with its
  larger view and Mermaid text. The flow of each behaviour is drawn in the
  map itself; the details panel keeps attributes, level, links and the
  diagram's Mermaid text. `sdmap diagram sequence` is unchanged.
- The layer switches of the UML view; views replace them.

### Added

- The map view shows a library's public Java API in an area Java API,
  grouped by class; a map that exposes endpoints, channels or jobs leaves
  its `java` contracts out.
- Zooming into calls in activities: a large enough action shows the
  activity of the method it calls, a lambda that of its body, an internal
  step its calls one by one with the activities of the bean's helpers
  among them, as deep as the calls go. The camera moves into what a node
  holds once it fills the screen, so that no zoom is too deep; the link
  (`in=`) and the Back button keep the place. A call that leaves the
  application by a contract (`requests`, `publishes`, `writes`, or
  `reads` of a dataset) names it and ends there; a recursive call shows
  "↻". The bean's file `uml/f/<box>.js` also holds the activities of the
  helpers that its behaviours reach.
- The Database area also shows stored routines (`db_routine`) and the
  attribute `flyway` (the migrations of a table or routine), and the
  attribute `jpa` of entities and their tables.
- Behaviour boxes show the activity of their method, drawn from its
  control flow as a UML activity diagram: actions for calls of other beans
  and of the bean's behaviours, which fly to that behaviour on a click
  (the browser's Back button returns); internal steps for chains of calls
  of helpers, libraries and the JDK, naming the beans and resources the
  helpers reach; fields read left and written right of a step; the
  method's parameters and result on the frame; decisions, loops, protected
  regions and their handlers. Activities show by default; the toolbar and
  a dot in each box switch to the sequence diagram, and the link keeps the
  choice. The activities of a bean's behaviours are in `uml/f/<box>.js`,
  loaded when one of them is drawn, and laid out in the page.
- Behaviours in the UML view: a Spring bean shows a box for each of its
  entries and public operations (from seven on, in a grid inside one box
  "Behaviour (n)"), and zooming into one shows its flow as a sequence
  diagram, drawn in the page from the calls the map already has. The
  lifelines are beans; a call of another bean's method or of one of the
  bean's own behaviours is a `ref` frame with that method's flow drawn
  small inside it; the bean's private helpers are followed into; a plain
  getter or setter is a mark of the state it reads (◇) or writes (◆). A
  flow longer than 22 steps goes on in sections side by side, and one of
  more than 200 steps ends with a note that more calls are left out. A
  flow is drawn once a step of it is 8 px high on screen, and a redraw
  makes at most 6,000 elements of flows. Showing the
  java level of a bean hides its behaviours. A search hit or link to a
  behaviour flies to its box.
- A bean's state compartment (its properties from getters and setters) is
  shaded green.
- Data files: a bean box lists its `state` and `behaviours`; each call of
  a method names the bean of the callee's class, if there is one, and a
  call of a getter or setter is `["get" or "set", field, class, bean]`;
  each diagram file lists the methods that the flows of its beans need
  (those that serve an entry and the beans' private helpers) and the
  `names` of other elements they show. The calls of the spring view now
  come from the whole map, so that bean operations have them.
- Levels for all boxes of a kind: the tools offer, for each kind of box
  with levels (such as `spring`), the level all of them show; a box
  switched on its own is marked with a dot, and choosing a level for all
  drops such single choices. The panel of a bean offers to show its level
  in all boxes of its kind.
- The page's address keeps the view, the selected element (by type and
  key) and the levels shown, so a link opens the same element on the same
  level, also in a later build of the map.
- Search hits on a lower level say where they lie, such as
  "in OwnerService (java)" (`where` in `search.js`).
- `sdmap diagnose map` also switches levels, of single boxes and of all.
- Levels in the UML view: a Spring bean shows its endpoints, jobs and
  public operations, and the names of its levels under its name
  (`spring | java`); a click on `java` shows the bean's classes with all
  their members in the same box, drawn smaller, and `spring` switches
  back. Each level has a diagram file of its own, loaded when shown; a
  search hit on a class shows its bean at the `java` level.
- `SdmapWebmap.Fuzz`: measures how smoothly the UML view of a built map runs,
  by driving a headless Chromium-based browser over the DevTools protocol
  (through a pipe, without a network port and without new dependencies)
  along repeatable random paths of zoom, pinch, pan, jumps, view switches
  and Fit. Its report holds only numbers and step names. It replaces the
  Playwright script `test/browser/fuzz.js`.

- The UML view offers the views of the map (by default, for a Spring
  application, `augmented` with beans framed by stereotype, which the page
  opens with, and `code`), each with its own layout, in `uml/v/<view>/`
  beyond the first; a selector in the toolbar switches between them. Beans
  and their classes link to each other across views, along whole chains of
  representers (a gRPC service names the class its bean represents).
- Sequence diagrams in the details panel of an HTTP endpoint, a scheduled
  job or a calling method: one level of calls at first, each call opens and
  closes, with lambda bodies inlined, recursion marked, at most 500
  messages, a larger view and the Mermaid text of what is open. The diagram
  files list each method's calls in order and the methods of entry points.

- The component diagram of the UML view shows the artifact's interfaces in
  UML notation: the provided HTTP API as a ball, the required database and
  configuration as sockets, with name and count. A click selects the area
  that holds the content; a port hides with the layers of its content.

- UML view, the new default: the map as nested UML diagrams that reveal
  more detail the further you zoom in, with layers, search, a details panel
  with links, and the Mermaid text of each diagram. Inner diagrams are
  separate files loaded on demand, at most 200 are kept in memory, and only
  boxes and edges in view plus a margin are drawn; panning and zooming move
  and scale the drawn picture and redraw only now and then, so large maps
  stay fast. Fit shows the component diagram alone; an inner diagram fades
  in once its typical box is a few pixels wide on screen, and its edges
  once its boxes are large enough to tell lines apart, with a placeholder
  while large boxes load. Boxes too small for text are drawn as one
  outline path per kind; boxes carry no transform and fades use fill and
  stroke opacity, so the browser lays out, paints and composites far less
  on each redraw; loaded diagrams wait for the redraw after the last move,
  the picture is not hit-tested while it moves, and box frames thousands of
  times larger than the screen are cut to the drawn area. Edges with
  neither end in the drawn area are left out. Edges and selection lines are cut to
  the drawn area, so that zooming deep into a diagram does not freeze the
  page drawing the dashes of edges millions of pixels long.
- Package diagrams of more than 40 packages show as a grid without edges;
  a selected package gets arrows to the packages it uses and that use it,
  and the details panel lists both. Inner diagrams waiting to load fill in
  from the middle of the screen outwards.
- The tile view stays available through a switch and loads only when used.
- Browser tests (Playwright, test-only) that check the UML view renders
  cleanly, including a map of 20,000 classes.

- Output `webmap`: a static, offline web page that shows the map like a
  geographic map, with zoom levels from the artifact down to methods, layers
  to show and hide, search, and a details panel with links.
- Deterministic squarified treemap layout with integer coordinates.
- Bundles Leaflet 1.9.4 (BSD-2-Clause).
- Shows the attributes of endpoints, configuration keys, tables, templates,
  jobs and files, and the `spring` attribute; draws links found by a
  heuristic dashed and marks them in the details panel.
