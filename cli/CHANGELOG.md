<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Changelog

All notable changes to `sdmap_cli` are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- The map of an Elixir or Erlang release says where its libraries come from, under which licenses, and
  which further ones only development needs, if its source code is known.
- The connector and analyzer `npm` are part of SDMap: `sdmap add` finds an Angular or Nx
  workspace, and the map shows its applications and libraries with the packages they need.
- Connector `source_code`: with the source code of an Elixir or Erlang release, the map has the names of
  parameters, types and descriptions. `sdmap add` notes it with the release.
- `diagram sequence` shows a listener that waits for the transaction at the end of the one that
  a `TransactionTemplate` begins, too. Without a transaction it says that the listener does not
  run, or shows it at once with `fallbackExecution`. `query chain` and `query impact` say
  `after commit or at once without a transaction` of such a listener.
- `query chain --view code` says under which conditions, and whether again and again, the code makes each
  step (`condition` and `repeated` in JSON). `diagram sequence --view code` shows data accesses, routines of
  a database, and where the depth ends a call.
- `query chain`, `query impact`, `query path` and the diagrams show what a pipeline runs for
  each element (`for each Order`, `if kept`, `may stop early`, `if present`), no longer as
  `(possible)`. A listener that waits for the commit stands in `loop for each … sent` if the
  event is sent in a loop.
- No chain ends without a word. `diagram sequence` follows a chain over events and requests
  to its end in a view with abstractions (`--depth` still bounds it). It and
  `query chain` say `goes on, not shown` where `--depth` cuts one (`cut` in JSON).
  A diagram that is longer than Mermaid draws leaves out its last steps and says so.
- `query impact` follows what triggers an element into the other maps that send to it
  (`← map orders`), in JSON as `across` of each entry of `upstream`. A message that no map
  sends says `no publisher among the maps`.
- `diagram sequence` shows a listener that waits for the transaction where that ends, behind
  what the sender does after it sent the event. It, `query chain` and `query impact` say
  `listeners in any order` where nothing fixes that (`any_order` in JSON), and show what a
  constructor does where the object is made, with its condition instead of
  `condition unknown`.
- `query impact`, `query chain` and `query path` say of each effect that it happens in another
  thread (`asynchronous`) or in a phase of a transaction (`after commit`), also of what the
  code starts itself, such as with `@Async`, an executor or a `CompletableFuture`, unless it waits
  for that. What lies behind such an effect has it too, also in other maps, and so have
  the entries under `triggered by`. In JSON, `later` stands at each of them.
- `query chain` and `diagram sequence` say when a listener runs: after the commit, after the
  rollback, or under its condition. An event that a listener returns, a reply by `@SendTo`, a
  forward and a dead letter say when they are sent instead of `condition unknown`.
- Queries and diagrams follow beans whose type is one of a library, such as a `Runnable`, a
  `Function` or a `BlockingQueue`, to what their code does, and name tables whose names come
  from the configuration.
- Queries and diagrams follow code into the JARs that an application bundles, as if all
  classes were in one JAR: repositories, tables, files and URLs that a caller names,
  lambdas, entity listeners, filters and controller advice.
- Queries and diagrams follow elements of a Reactor sink from `tryEmitNext` to the functions
  that work with them.
- The analyzer `java_http`: queries and diagrams follow requests of the JDK's own HTTP
  clients to the code that answers them.
- The analyzer `java_kafka`: queries and diagrams follow messages of Kafka's own clients
  from `KafkaProducer.send` to the code that works with what `KafkaConsumer.poll` gives.
- `query chain`, `impact` and `path` take `--verbose`, which lists the notes of the analysis.
  Without it, they and the sequence diagram only say how many there are.
- The analyzer `java_queue`: queries and diagrams lead on from the code that puts an object into
  a queue of `java.util.concurrent` to the thread that takes it out.
- The CLI bundles the analyzer `java_external`: every output names the calls of
  libraries whose effects are not known, such as a cloud storage or a payment provider.
- `query impact` says only of what is in a loop, or where an exception is caught, that it is
  possible for this reason, not of all that the function does.
- `query impact` says of a write that it stays even if an exception follows, and no longer
  that it is only possible for this reason.
  It says so only where the exception may come after the write, not where it needs the call
  that writes to give no result (`if (result == null) throw …`).
- `query impact`, `path` and `chain` and the sequence diagrams say `possible` and "in a
  transaction that only reads or may be rolled back" of a write that may not be stored for
  this reason.
- `query similar` and `diagram structure --similar` name the structures of
  the user's other maps that hold the same data: a class that a call, an
  endpoint or a message carries pairs with the class that the contract it
  meets in another map carries in the same role, with the map, the
  contracts and fields paired by name; `possible` where the contracts only
  may meet. Estimates and families stay within one map and say so.
- `query show`, `impact`, `path` and `chain` and the sequence diagrams name what the
  analysis does not know at the elements that they show, as notes: `lines 195, 220:
  the path of a file access has no constant part, so the file is not known`. The
  JSON has them in `notes`.
- The CLI bundles the analyzer `java_jdbc`, which finds the tables that code
  reads and writes through plain JDBC, without Spring.
- Sequence diagrams show a call that takes one of several texts, such as
  `db.update(paid ? a : b)`, as an `alt one of 2 texts` with what each does.
  Before, they showed all of it in a row. Queries say of each effect that it
  happens `with some of its texts`.
- `sdmap query path` finds a way that leaves the map and comes back into
  it through other maps, where the map has none of its own. `--from-map`
  and `--to-map` name the map of `FROM` and of `TO` where several maps
  have them. A `FROM` that is itself a request or message going to
  another map goes on where it is met. In a map the flow only passes, the
  path ends at `← leaves the map` instead of `← target`.
- `run`, `build` and `clean` write beside each Mermaid output's folder
  `<folder>.across.md`: for each sequence diagram whose flow leaves the map,
  the contracts it leaves through, with links to the diagrams of the other
  maps it goes on in.
- `sdmap query show` and `links` name where a contract meets contracts of
  the user's other maps: `across out`/`across in` lines and `meets` links,
  where it goes on and where it comes from. `webmap.across.js` holds the
  contracts that come from other maps as well (`from`).
- Queries and diagrams mark a table that only SQL in the code names and nothing in the map defines:
  `invoice (known only from SQL)`.
- `sdmap query chain`, `impact` and `path` follow a flow into the other
  maps of the user, under `→ map NAME`: where several maps offer a request,
  `→ one of:` names them all; `path` finds the way from one map into
  another. `--no-cross` stays in one map. The pairs are kept in
  `across.bin` in the cache folder and renewed by `run`, `build` and
  `clean`; the server answers across its maps.
- `sdmap diagram sequence` goes on in the other maps in a view with
  abstractions: each map's lifelines stand in a box `map NAME`, a
  request that several maps serve is an `alt` with a branch for each, and
  `--no-cross` stays in one map.
- The web maps of the user's maps are linked: `run`, `build` and `clean`
  write beside each web map's folder `<folder>.across.js`, which says where
  its flows go on in the other maps' web maps (empty where they go on in no
  other, and for a map of `--config`).
- `sdmap add` writes `services` with the name of the map, under which the
  other maps reach the application.

- Queries and diagrams say of a write that the framework makes later, such as of
  an object that JPA loaded and the code changed: `(at the end of the
  transaction)`.
- `sdmap diagram structure` and `--structures` print all classes that a
  structure reaches, up to 400, instead of the nearest 60.
- Projects of SDMap: a configuration in `projects/<name>.json` of the
  configuration folder (`~/.config/sdmap`), whose folder `config.json` there
  names, is a map with that name. Its snapshot, map cache,
  outputs and the files of its server go to the user's folders after XDG
  (`~/.local/state/sdmap`, `~/.cache/sdmap`, `~/.local/share/sdmap`,
  `$XDG_RUNTIME_DIR/sdmap`), on macOS to those of `~/Library`, unless the
  configuration names a path in the project folder.
- `sdmap ls` lists the maps with their folders, when each was built last
  and where its web map is (`--format json` for scripts). `sdmap open MAP`
  opens the web map of a map in the browser of `$BROWSER`, `open` or
  `xdg-open` (`--print` prints its path).
- `acquire`, `build`, `run` and `clean` take the names of the maps to work
  on, from any folder, or `--all` for all of them, one after the other.
- `sdmap add [FOLDER]` makes a folder a project: from its `sdmap.json`,
  from `--source TYPE:PATH`, or from the Maven project or OTP release that
  SDMap finds there. `sdmap init --engine podman|docker|native` notes the
  engine of the shell function in the user configuration.
- The shell function `sdmap` works from any folder: it mounts SDMap's
  folders of the user and the folders of the maps a command works on at
  their own paths, opens the web map of `sdmap open` with the browser of the
  host, completes the names of the maps, and runs with the engine of `sdmap init` unless
  `SDMAP_ENGINE` names one. With `SDMAP_ENGINE=native`, it runs the release
  in the current folder.
- `sdmap query impact` shows what the entries do to a table: which creates,
  updates, deletes or reads its records (`accesses`) and from which value to
  which it takes a field such as a status (`values of status`). For an entry,
  `runs after` names the data it needs first and the entries that store it.
- `sdmap diagram sequence --view code` draws the frames of aspects round each
  alternative of a dispatched call, lambdas included, and round calls of
  methods without code, such as of a repository.
- `sdmap diagram sequence` shows code that a method runs in parallel as a
  `par` fragment, and where the method waits for it, in views with and
  without abstractions.
- `sdmap query chain` says `while audit runs` where a method has started
  `audit` in parallel and not waited for it (`while` in JSON), instead of
  `then, after audit`.
- `sdmap query aspects` lists what intercepts single steps of a method, with
  their lines (`at line 12`), and `sdmap diagram sequence` draws it as a frame
  round the call or at the step.

### Changed

- `query impact` says once what several requests, messages or written data lead to: behind
  the others stands `as behind … above` (in JSON, `same`).
- `query chain --view code` follows the same code as `query impact` and the diagrams: also
  hidden implementations of an interface and hidden listeners, and no longer methods that a
  call cannot reach. It shows the data that code reads, and puts what private code does where
  the code runs it, with `(in hidden code)` (in JSON, `hidden` and `through`).
- A view without private methods shows which texts a private method chooses between at the call of
  that method. It named a place in the private code, which is another one in the code that is shown.
- `query chain`, `query impact` and `diagram sequence` say `if none` for what runs only if an `Optional` has
  no value.
- Queries and `diagram sequence` leave out what a method does not do for the constants that a
  call gives it, such as the `else` of `finish(id, true)`.
- `query impact` puts more than 5 lines of `accesses` or `values of <field>` that differ
  only in the entry together: one line with the first 3 entries and how many more there
  are. `--details` lists all of them, JSON up to `--limit`.
- An answer with an error (`sendError`, `ResponseEntity.notFound()`) counts as an error:
  a dataset says what surely happens without one, and what stays although one follows.
- What code does in a stream, an `Optional` or a `Mono` is no longer called possible where the
  code shows that it runs, and is left out where it never does, such as in a `Mono` that
  nobody subscribes to.
- `sdmap query` and the diagrams show what a query of JPA reads or writes where it
  is executed. One of several queries, such as
  `(all ? em.createQuery(a) : em.createQuery(b)).executeUpdate()`, has the
  condition of the one that is created.
- `query aspects`, `chain` and `path` say `order not known among 2` of code that
  intercepts a place where nothing tells which runs first, and `one of 3` of the
  handlers of an error. In JSON, such a link has `among`.
- `query aspects` names the validation of an object behind `@Valid` as one
  interceptor (`Validation of Order`), then its checks and those of the objects in
  it. Triggers and effects of `impact`, `chain` and `path` stay as they were.
- `sdmap diagram` reports an element that names several elements as
  `query` does, with a line for each and `[ambiguous_element]`.
- With several maps, `query` and `diagram` say why each map fails, not
  only the first.
- `sdmap help --help` prints the help of `help` instead of an error.
- The help of `query` no longer says that a question does not follow a
  flow into another map.

- `sdmap server` keeps all maps of the user in memory, or those of
  `--map NAME` (repeatable): one server for the user, started and asked from
  any directory, that answers `query` and `diagram` for any maps they ask.
  `server status` lists each map with its state. `sdmap build` and `run`
  have the server load the map again, also one added after its start;
  `sdmap clean` takes the map out of it instead of stopping it.
  `--max-memory` keeps the server from starting when the maps take more and
  says what each took (`[max_memory]`); a map that grows past it later is
  answered from disk, with a warning. `--config FILE` keeps a server of its
  own. Its files are `server.state` and `server.log` in the folders of the
  user, and its protocol is `SDM2`. The shell function runs it as one
  container, `sdmap-server`, that sees only the folders of SDMap.
- `sdmap query` and `sdmap diagram` ask all maps, wherever they run, or only
  those of `--map NAME` (repeatable). A list gives each map's results under
  a line with its name, indented (none with one map), and `--limit` holds
  for each map; a question about one element is answered by the one map
  that has it, and an element in several maps is an error that names them.
  A map that is not built yet is skipped and named. `--config FILE` still
  asks only the map of that file. The Bash completion completes `--map`
  and asks the maps a command names for views and elements.
- `--format json` of `sdmap query` is `sdmap-query/2`: `maps` lists each
  answering map with its name, title and sources instead of `map` and
  `sources`, and each result names its map.
- `sdmap diagram` ends the error for an unknown entry, method or structure
  with `[unknown_element]`, as `sdmap query` does; the entry points it lists
  follow on their own line.
- The text of `sdmap query` lists (`find`, `show`, `links`, `entries`,
  `chain`, `aspects`, `views`, `similar`, `family`) is aligned in columns,
  separated by at least two spaces instead of tabs; a cell longer than 48
  characters, such as a long key of a method, does not widen its column.
  Scripts read `--format json`.
- `sdmap query links` marks a link that may run or not with `(possible)`.
- `acquire`, `build`, `run` and `clean` without names or `--all` do nothing
  and say so, also in a project folder; `--config FILE` still names a
  configuration instead.
- SDMap no longer looks for `sdmap.json` in the current folder or above it;
  `sdmap add` makes its folder a project, and `--config` names it.
- `query path` marks a request that the caller does not wait for
  `(asynchronous)`, in the JSON output as `later`.
- `sdmap query impact` and `sdmap query path` answer in a fraction of the
  time, with and without the server. If only `--depth` is too small for a
  path, the note names the least one that it takes.
- `sdmap map-server` is now `sdmap server`, without the old name; its files
  are `server.state` and `server.log`, and the diagnostics
  `[outdated_server]` and `[server]` replace `[outdated_map_server]` and
  `[map_server]`.
- `query impact`, `query chain` and `query path` show an event behind what
  runs before it on the same line, such as the write of a publisher of the
  application's own (`outbox.publish(new Shipped(id()))`).
- `sdmap diagram sequence --view code` draws the calls in the branches, loops
  and `catch`es of the code, at each place that makes them, instead of each
  once in a row.
- `sdmap diagram sequence` in a view with abstractions draws the uses in the
  blocks of the code: `loop` with its condition, `alt` and `opt` nested as
  the branches are, `critical` with an `option` for each `catch`, and a note
  where a branch ends the method or leaves a loop. It drew each use in one
  `opt` with all its conditions in a row, a loop as a condition and the code
  of a `catch` as if it always ran.
- Conditions in `query` and `diagram` read `more()` instead of
  `not (!more())`.
- `sdmap diagram sequence` gives the same diagram with and without the query
  index. Without it, a call through an interface went to every
  implementation, also to those that it cannot reach.

- `sdmap query aspects` names the classes for whose objects an aspect on an
  inherited method runs, if not for all (`on objects of …`); `sdmap diagram`
  shows it only for calls on these.
- `sdmap query impact` and `path` show what an aspect does before a method,
  what the method does and what the aspect does afterwards in this order.
  A path to an effect of the method no longer leaves out the aspect.
  `query chain --view code` shows such an aspect again behind the method,
  marked `(goes on)` (`resumed` in JSON).
- `sdmap query path` marks effects that may not happen as `(possible)`, as
  `query impact` does (`possible` in JSON).

- `sdmap diagram sequence --view code` shows what an aspect calls after it
  goes on to the call behind the call also when it reads the map from the
  cache, and a call that the aspect makes on both sides twice.

- `sdmap diagram sequence --view code` shows for a call through an interface
  only the methods that it can reach, as `query impact` does, instead of
  every implementation. The labels of narrow frames show no garbage.
- `sdmap diagram sequence` shows what an aspect does before and after it
  goes on to the call round the call, and what only runs if it goes on, or
  if the call fails, in an `opt` that says so.

- `sdmap query chain` marks a step behind code that does not always go on
  to it as `(possible)` or `(never runs)`; `query aspects` tells where such
  code sits (`may not proceed`, `never proceeds`).

- `sdmap diagram sequence --view code` names the lifeline of a contract
  with its technology behind the name, `OrderPlaced (spring_event)`, as
  the default view does, also the contract the diagram starts at
  (`GET /orders (http)`). A class and the event of its name were two
  lifelines of one name.
- `sdmap query impact`, `query path` and the sequence diagram show the
  name of the map for every contract; their own rule that cut a technology,
  a namespace or a package is removed. The lists (`find`, `entries`,
  `chain`, `links`, `show`) and the JSON answers name an HTTP call to
  another service `POST /payments` instead of `payments POST /payments`,
  a gRPC method `Greeter/Chat` and a configuration source `DB_HOST`. The
  old long names no longer name an element; an id, `TYPE:KEY`, a key,
  `TYPE:NAME` or the name do.
- `sdmap query path` and the sequence diagram of a view with abstractions
  name a contract as `query impact` does, by its name in the map:
  `publishes spring_event OrderPlaced` instead of the class with its
  package, and a table as its mapping writes it (`orders_AUD`). Before,
  both built the name from the address of the contract.
- `ELEMENT` may be `TYPE:NAME`, such as `channel:OrderPlaced`, where a
  class and its event share the name. The message for an ambiguous
  reference names it.
- `sdmap query impact`, `query path`, `query chain` and the sequence
  diagram of a view with abstractions follow a JAR that several
  applications of one map contain only in the application the question
  is about. The JAR's code is in the map once and publishes the event of
  each application; an endpoint of one application therefore showed the
  event twice, with the listeners and tables of the other application,
  and `triggered by` of a table of one application named the endpoints
  of the other. A question about a method of the JAR itself still shows
  every application, each event with its own listeners. A map of one
  application answers as before.
- `sdmap query impact` no longer marks an effect as `(asynchronous)` or
  `(after commit)` if a listener that runs while the sender waits makes
  it too. Of two listeners of one event that do the same, one of them
  asynchronous, the answer took the one whose class name sorts first, so
  the effect could read as if it only happened later. The listeners that
  run while the sender waits now come first, in `query impact` and in
  `query path`, and what both do stands without the mark; `--details`
  still names both methods. Where a later listener stood before another
  one, the order of the effects changes with it.
- `sdmap query impact` gives what a listener method that several beans
  inherit does through a method of each bean as sure. A listener in an
  abstract class that calls a method on `this` which each bean overrides
  runs once for each bean, so each of these methods runs; before, their
  effects had `(possible)`, as if only one of them ran.
- `sdmap query impact` marks what the handler of a failure does as
  `(possible)`. The effects of code that runs only where a place fails
  (an `intercepts` link with `phase: after_throwing`, such as the
  handler of an exception of a web controller) stood under every
  endpoint that the code intercepts as if they always happened. They now have `(possible)`, in
  JSON `"possible": true`, unless the endpoint makes them for sure
  another way. The map itself does not change.

### Added

- `sdmap query impact` says where else on the way an effect is made.
  Each effect still stands once, with what lies behind it. Under a
  request, a message or written data whose code makes it too, a line now
  names it with `(repeated)`, without what lies behind it, in the order
  of the code: `write «sql» stock (repeated)` under the event whose
  listener writes the table that the publisher writes itself. Two
  listeners of one event that make the same effect are one place, so
  there is no second line. The JSON answer (`sdmap-query/1`) has a new
  list `repeated` next to `downstream`, each entry with `link`,
  `element`, `via`, `possible` and the contract it is behind as
  `through`; `downstream` is unchanged.
- The CLI bundles the analyzer `reactor`, which marks the chains of
  operators that Java code writes with Reactor's `Mono` and `Flux`.
- The CLI bundles the analyzer `java_cli`, which finds the commands of
  Java command line programs written with picocli or Spring Shell.
- `sdmap query entries --technology beam` lists the public API of the
  applications of an OTP release; a release that exposes nothing else
  lists it on its own, as a Java library lists its Java API.
- `sdmap diagram sequence` of a command of a command line starts at the
  code that runs it and shows only its branch: `sdmap build` shows
  `SdmapCli.command/2` with the build, no longer the parsing of all
  options.

- `beam_io` finds the commands of a command line and their options: in
  SDMap's own map, its 27 commands, such as `sdmap query entries`, are the
  interface "CLI", each with the options it takes.

- `sdmap query impact` and `sdmap query chain` list what an object does
  that the code hands to a library which may call it back (a `Runnable`
  given to an executor, a started `Thread`, a listener that registers
  itself), marked `(possible)`.
- The CLI bundles the analyzer `beam_io`, which finds the files that
  Elixir and Erlang code of an OTP release reads and writes and the
  environment variables it reads.
- The shell function `sdmap` of `cli/shell/sdmap.sh` mounts the local Maven
  repository read-only into the container for `acquire` and `run`.
- The CLI bundles the connector and analyzer `maven`, which map all modules
  of a Maven project from its folder.
- With `SDMAP_ENGINE=native`, the shell function `sdmap` of
  `cli/shell/sdmap.sh` runs the release instead of the container image,
  from any folder below `sdmap.json`, and `sdmap update` builds it.
- `query similar` and `query family` show the properties of a graph
  database's nodes and relationships.
- The CLI bundles the analyzer `neo4j`, which finds what code does with a
  graph database through the Neo4j Java driver and Neo4j-OGM.
- The CLI bundles the connector `otp_release` and the analyzer `beam`,
  which map an OTP release.
- The CLI bundles the analyzer `grpc_fallback`.

- `query chain` and `diagram sequence` pass the producer interceptors of
  the Kafka template a send is made on and the interceptors of the
  listener container factory that runs a listener.

- `query chain` and `diagram sequence` pass the interceptors of the
  Spring HTTP client bean a request is made on, in the order registered,
  and of OpenFeign clients (their `RequestInterceptor` beans).
- `diagram sequence` frames a request with the interceptors of the client
  it goes through, such as a gRPC channel's client interceptor, and those
  of its contract with `side: "out"`.
- `query chain` passes the interceptors of the client a call goes
  through, such as the client interceptor of a gRPC channel (with
  `--view code`).
- `query aspects`, `chain`, `impact` and `path` and sequence diagrams
  include the default entity listeners and callbacks of JPA's
  `orm.xml`.
- The built-in dialect `htmx` and analyzer `js`: htmx requests and the
  functions and navigations of HTML event handlers are interactions of
  the map.
- The CLI bundles the dialect `thymeleaf_spring` (`sdmap_thymeleaf_spring`):
  Thymeleaf templates of Spring MVC get the URL of their page, the
  classes and fields their forms carry and show, the validation errors
  they show and the message texts of `spring.messages.basename`; the
  flow of the pet clinic fixture shows "Save owner" ending with `error`
  on the edit form or `ok` on the owner's details.
- `sdmap query impact` lists, for a class, a data type or a table, where
  its data meets a human (`information`, also in the JSON answer), and
  `sdmap query chain` goes from an interaction to the classes it carries.

- `query chain`, `impact` and `path` and sequence diagrams follow JPA
  cascades: saving an entity writes the tables of the entities it
  cascades to and runs their callbacks.

- `sdmap diagram sequence` frames a call that saves, removes or finds an
  entity with its callbacks, as the web map does.

- The CLI bundles the dialect `thymeleaf` (`sdmap_thymeleaf`) of the
  analyzer `html`: a layout's navigation becomes one shared area, links
  and forms send to the addresses of their link expressions, and message
  keys get their texts. A test builds the pet clinic fixture
  `petclinic-thymeleaf-app` end to end.

- `sdmap query chain` and `impact` pass the JPA callbacks of a save, remove
  or find (see `sdmap_core`). The views show methods that run as
  cross-cutting behaviour, such as package-private callbacks, as well.

- The output `mermaid` documents user interfaces: their flow, screens and
  interactions (see `sdmap_mermaid`). A test builds the pet clinic fixture
  `petclinic-app` (plain HTML pages) end to end.
- `sdmap query aspects` lists the callbacks of an entity class, such as
  JPA lifecycle callbacks, with their events (`event persist, update`).

- The CLI bundles the analyzer `ui` (`sdmap_ui`): where the interactions
  of a user interface lead, from the templates that the code serving
  their requests renders, and `unserved_request` diagnostics.
- The CLI bundles the analyzer `html` (`sdmap_html_analyzer`): screens,
  forms, links and buttons of an artifact's HTML documents and templates,
  the interactions they offer and the requests they send. The
  configuration's `dialects` member gives dialects options or excludes
  one.
- `diagram sequence` frames the calls that cross-cutting behaviour
  intercepts, in both views.
- `sdmap query aspects ELEMENT`: what intercepts a method, contract or
  class, from the outside in with stage, phase and pattern, and where code
  that intercepts runs. `sdmap query chain` shows the code that intercepts a
  place as `intercepts` steps with stage and phase.
- Bash completion of elements: after `query show`, `links`, `chain`,
  `impact`, `similar`, `family` and `path`, and after `diagram sequence`
  and `structure`, a Tab completes the names and keys of the map that
  start with the word, ignoring case, quoted for the shell. The project's
  map server answers at once; without it, `sdmap` answers from the cache
  (slower; the function of `sdmap.sh` starts a container for it). A hint once
  per shell says to start the map server.
- `sdmap query complete WORD [--view NAME] [--limit N]`, for the completion:
  the names and keys in the view that start with `WORD`, ignoring case,
  one per line as they are; if cut, a last line `# N results, showing M;
  common prefix:` with their common prefix after a tab.

### Changed

- Everything that is only possible says "(possible)", in queries, diagrams and the web map.
  "(heuristic)" is gone, and so is the mark on what the code says surely, such as a
  statement or a URL that is followed through the code.
- Handlers of errors, such as `@ExceptionHandler` methods, are shown only for methods that
  their errors may come out of: not where a `catch` stops the error on the way, and not
  where the method takes or calls nothing that causes it.
- `sdmap run` and `build` need about half the memory while they analyze JARs, and a
  fifth to a third less while they write: the VM keeps one of the large blocks of memory
  it has freed, not ten (`+MMmcs 1`; one in `ELIXIR_ERL_OPTIONS` comes later and wins).
- `query impact --details` and its JSON name the methods of an effect (`via`) with
  the fewest requests, messages and written data between first.
- `query chain`, `impact` and `path` and the sequence diagrams of beans name all
  libraries with unknown effects in one line, after the places where one effect is not
  known. JSON still has each place.
- `diagram` repeats only the warnings about the code that it shows.
- In sequence diagrams, what runs at a call beside its flow stands in lines instead
  of one long text: the event once (`also possible on persist:`), and below it a line
  for each.
- Every output shows as `possible` what was shown as sure without a reason: lambdas
  that a library may not run, such as in a reactive chain that the method only
  returns, tables that JPA writes or reads only for objects that exist, and what
  `deleteByName` finds.
- The tree of `sdmap query path` shows up to 60 characters of a condition instead of
  40, so that conditions that differ at their end can be told apart there. The list
  below it has all of them whole.
- `diagram sequence` shows an aspect, filter or callback as a message where it runs
  (`«aspect» check()`), with a frame only for code round the call, and what
  the map knows no flow of as a note (`also: Transactions`). Before, each
  was a frame in a frame. In a view with abstractions, each of them has its own
  note with its uses.
- `sdmap query impact` names a component by its stereotypes from the map
  (`«service» OrderService`, `«gen_server» Cart`), no longer `«bean»`.
- `sdmap map-server` keeps only one map in memory: when a build has a new
  map, the server lets go of the old one before it loads it. The next
  question waits for that.
- `bin/sdmap` starts the VM with a binary heap of at least 512 MiB per
  process (`+hmbs`; `map-server serve` with 8 MiB), so that a process that
  keeps more binaries than the VM's default allows is no longer collected in
  full at every garbage collection. A build did so for a different time in
  each run. Shopizer builds in 13.4 instead of 15.9 s and takes about 200 MB
  more memory; H2 builds in 31.6 s instead of 33 to 45 s. A
  `+hmbs` in `ELIXIR_ERL_OPTIONS` overrides it.

- `sdmap query impact`, `chain` and `path` list what a method does in the
  order of its code: an effect of the method itself stands between its
  calls where the code makes it, a read is no longer listed last, a
  lambda counts where it is used, and code in `try`, `catch` and
  `finally` in the order of the source. `impact` shows an effect once,
  where the fewest requests and messages lie between: a table that a
  method writes itself stands on its level, not only under an event
  whose listener writes it too. An effect behind an interface call that
  reaches one implementation for sure is no longer `(possible)`. An
  effect of a listener that runs later says so: `(after commit)` for a
  listener bound to the sender's transaction, `(asynchronous)` for one
  that does not run in the sender's thread; in JSON, the field `later`.
- In a view that hides private functions, what such a function calls and
  does stands at the call of the function (the links have its `lines`),
  not at the end of the calling method.

- `sdmap query impact`, `chain`, `path` and `aspects` follow a call of an
  interface method, or of one that other methods override, to the
  implementations that the web map's activity shows for it: on a field
  that holds one injected bean, the effects of the other beans of the
  type are no longer listed as `(possible)`.

- `sdmap query` follows calls through every hidden function, such as a
  private method or an Elixir `defp`, not only through lambdas: `chain`
  and `links` reach the shown functions behind it, in the order of the
  code. `chain SdmapCore.Build#run/2` on SDMap's own map now goes on to
  the analyzers and outputs instead of stopping after 4 steps. What a
  hidden function reads, writes, requests, publishes or renders shows at
  the shown function that calls it, so `chain` of a method whose private
  helper writes a file now shows that file.
- Building the release needs Elixir 1.18 and Erlang/OTP 26 or later
  instead of Elixir 1.20, so the packages of Ubuntu 26.04 and Fedora 44
  are enough. With an older Erlang/OTP, `mix` stops with a message.

- Queries and diagrams name code elements by the new types of the
  specification: `unit:KEY`, `function:KEY` and `namespace:KEY` instead of
  `class:`, `method:` and `package:`, also in `--type` and in the output.
  `query impact` names a unit or a function by its kind in its language,
  such as `«method»` or `«class»`.

- Renamed the Mix application `sdm_cli` to `sdmap_cli` and its modules from
  `SdmCli` to `SdmapCli`.

- Renamed from SDM to SDMap: the command is `sdmap` (release `sdmap`,
  `bin/sdmap`, container image `sdmap`), the default configuration file
  is `sdmap.json`, the default directories are below `sdmap/`, and the
  environment variables are `SDMAP_*` (for example `SDMAP_IMAGE`,
  `SDMAP_ENGINE`). The shell functions are in `cli/shell/sdmap.sh` and
  `cli/shell/sdmap-completion.sh`. JSON query results have the format
  `sdmap-query/1`.

- `acquire`, `build` and `run` write their steps like `cargo` on standard
  error (`Acquired`, `Analyzed`, `Built`, `Wrote`, `Finished`), with a
  progress display and bars in a terminal; standard output stays empty.
  Warnings and errors are printed as blocks (`warning[code] message`) as
  soon as they are known; warnings name Java classes without their package
  and say where they come from only with the new option `--details`.
  Logs of `--verbose` go to standard error, one line each.
- Every line of the progress display is a bar, 30 characters wide:
  `Checking` over its two steps, `Analyzing` over the analyzers that may
  run, `Building` over the elements and links of the map as they are
  checked.
- Work inside a step shows as a tree of bars below it: the running
  analyzer with its sources, the current source with its classes, steps
  or templates, and the output being written with its steps. All bars
  start in one column.

- `query impact` answers in Markdown: the sections `## element`,
  `## triggered by`, `## effects` and, for data, `## shown to users`, each
  only if it has items. Technologies are stereotypes (`«sql» orders`),
  verbs are `read`, `write`, `publish` and `request`, and an effect behind
  a request, message or table stands indented under the effect it lies
  behind instead of `after …`. The methods (`via …`), the element itself
  among the triggers and the summary line are gone. Notes say when no
  code of the map publishes a trigger or receives a message or request.
  `--details` adds the methods, the id (8 digits) and the key of each
  item in double quotes, ready to copy into another query. The JSON
  answer is unchanged, except that `called` of a trigger is now right for
  every trigger.

- `_sdmap_served` and `_sdmap_cache_dir`, the shell client of the map server,
  moved from `shell/sdmap.sh` to `shell/sdmap-completion.sh`, which `sdmap.sh`
  loads, so that the completion of the release can ask the server too.

### Removed

- The option `--no-cache` of `build`, `run` and `diagram`. The cache is keyed by the content of the
  snapshot, the configuration and the code of SDMap, so it never gives an older result. To
  analyze in any case, such as to measure the time, remove the folder of the cache.
- The release no longer carries Leaflet's license
  (`BSD-2-Clause-Leaflet.txt`): the web map no longer bundles Leaflet.

### Fixed

- A release built in a checkout no longer carries the files that Dialyzer keeps there.
- `query chain` and `diagram sequence` show what a repository reads when a method saves an object
  with it, as `query impact` already did.
- `query chain` says `no listener in the map` of a message that nothing receives, and the Mermaid
  diagrams across maps `no listener among the maps`. They said `no provider`, which holds
  for a request only.
- `query chain --view code` and `diagram sequence --view code` say where a flow ends as nothing in
  the map receives the request or the message (`end` in JSON). They ended without a word.
- A call of an interface with one implementation is shown as possible where a class that could not
  be read may implement it too.
- Queries and diagrams say "possibly no provider in the map", and so for listeners, publishers
  and entries and among several maps, where a class file or an artifact could not be read: it may be
  there. In JSON, `"unread": true`.
- Code after a call that can throw nothing, in the same `try`, is no longer shown as conditional
  (`unless … is thrown`): the analysis says which calls throw nothing (`throws: false`), except where
  something that intercepts the called method, such as the commit of a transaction, may throw.
- Queries and diagrams no longer show what follows the sending of an event as sure to happen if a
  synchronous listener always throws. They show the handler that catches the error of a listener.
- What one call reads is shown before what it writes: a removal reads the lines of an order
  before it deletes them.
- `query impact`, `path` and `chain` no longer say that code which uses a generic service
  may read and write the tables of all other repositories of the application. They name the
  same effects as the web map.
- `query impact` says `(conditional)` of an effect that the code makes on some of its ways
  only, such as in a branch or after an early `return` (in JSON, `conditional`), and so
  do the links between the Mermaid diagrams of several maps. Before, such an effect
  read as if it always happened. `path` names the decisions.
- `sdmap server start` with `--max-memory` no longer starts without a map if a question
  comes while that map loads and it does not fit. A map that is built again meanwhile is
  no longer let go of without the warning.
- `query chain` and `path` say `unless … is thrown` of a step in a `try` that a call
  before it may skip, instead of `always` or nothing. The JSON of `path` has items of
  kind `unless`.
- `sdmap query`, `sdmap diagram` and the web map show a handler of an error, such as one of
  `@ExceptionHandler`, only for the methods that its error may come out of. Before, every
  handler stood at every method.
- What a callback does that runs only when an entity is created, or only when it is
  updated, is `(possible)` where the entity is saved, unless the code shows which it is:
  then only the callbacks of that are shown.
- `diagram sequence` marks the request to code that only a pattern joins with it
  as `(possible)`, and shows this code also with `--view code`.
- `sdmap diagram` tells classes of the same name in one diagram apart by their package,
  as `participant p2 as com.shop.web.Orders`.
- `sdmap query chain` and the sequence diagram of a view with abstractions say
  `if the call goes to OrderPort` of what one of several classes does that a
  call may run. Before, they showed what all of them do as `always`.
- `sdmap query impact` and `sdmap query path` name each method by its own class,
  with the package where another class of the map has the same name:
  `shop.Order.pay` instead of `Order.pay`. The JSON answers are unchanged.
- `sdmap query links` says when an element has no links in the direction asked
  for, and how many go the other way. Before, it printed nothing.
- The help shows no space after an opening parenthesis: `(triggered by)`.
- `sdmap diagram` shows the fields of a bean's class in its box, and
  `sdmap diagram structure` takes a class that a bean represents. Before, it
  said that such a class "takes and gives no class of the map".
- Queries and diagrams show a listener with a condition
  (`@EventListener(condition = …)`) and what it does as `(possible)`, and
  `query chain` marks every listener that may not receive the message.
- `diagram` marks the message to a listener that may not receive it as
  `(possible)`, and `query impact` marks more effects of aspects and
  listeners as possible (see the changelog of `sdmap_core`).
- `sdmap query impact`: `triggered by` names the entries that set off an
  aspect, a filter, a callback of stored data or an interceptor of a client,
  the same that name it under `effects`. The last two were missing, and calls
  that pass no proxy counted.
- `sdmap query chain`, `impact`, `path` and `sdmap diagram`: a call
  passes a proxy if it is made on an injected object, also in the same
  class (`self.save()`), and not on `this` or on an object made with
  `new`, also where a super class or an inner class makes the call. Code
  that some calls pass and others do not is marked as possible.
- `sdmap diagram sequence` in a view without abstractions (`--view code`)
  shows an event or a request of a method where the code has it, among
  the method's calls, not behind all of them in the order of the names.
- After an update of SDMap, `sdmap build` and `sdmap run` replace a running
  map server by one of the new version, which loads the new map. It went on
  answering from the map it had, without a warning. A map server also stops
  by itself once its `map-server.state` is gone or of another server.
- The shell function `sdmap` shows the colors of `sdmap query impact` and
  `path` in a terminal while the map server runs, too: it now decides
  `--color auto` itself, as `sdmap` does without the server.
- `sdmap query chain` and `sdmap query impact` list what an advice does
  that runs after a method (`after`, `after_returning`, `after_throwing`)
  behind what the method does, no longer in front of it, and
  `sdmap diagram sequence` of a view keeps such an advice in the frame of
  the step it follows.
- `sdmap diagram sequence` no longer fails with a `KeyError` where a lambda
  implements an interface method of the map and makes a dispatched call
  itself. It shows such a lambda as one alternative of the call
  (`Client λ:12`) with the calls it makes (see `sdmap_uml`).
- `sdmap query chain` follows a call of an interface method in a lambda
  on to its implementations: the call keeps `dispatch`.
- Built with Erlang/OTP 26, as on Fedora 44, the CLI shows colors and the
  progress of `acquire`, `build` and `run` in a terminal, too.
- `sdmap diagram sequence` with an entry that is in the map neither as an
  entry point nor as a method answers at once (on a map of 163,003
  elements: under 1 s instead of 37 s, or 7 s through the map server). The
  error lists the first ten entries as `sdmap query entries` chooses and
  sorts them, instead of all entry points by name, and says how many more
  there are.
- `sdmap map-server` keeps the query index in memory, so that it answers
  questions several times faster again (on a map of
  163,082 elements: `query find` in about 65 instead of 600 ms, `query
  show` and `query chain` in about 10 instead of 20 to 70 ms). It takes
  about as much memory as the index takes on disk.
- `bin/sdmap` starts the VM with a literal area as large as the memory
  of the system or its cgroup, but at most a quarter of `ulimit -v`,
  instead of 1 GiB, so that a build of a large map shares its data
  between processes instead of working in turn. It is address space,
  which takes memory only as it fills; a `+MIscs` in
  `ELIXIR_ERL_OPTIONS` overrides it.

- The progress display of `acquire`, `build` and `run` no longer flickers:
  it is drawn over itself in one write, only when it changed and at most
  ten times a second, and a line that replaces it erases it in the same
  write. In a terminal, the cursor is hidden while the progress shows;
  `bin/sdmap` shows it again however the command ends.
- Durations of a minute or more read `1 min 5 s` or `1 h 2 min 5 s`
  instead of `65.0 s`; units that are 0 are left out.
- `query impact` names a gRPC method without the package of its
  service (`Pricing/GetQuote`), as the diagrams do; the key that
  `--details` prints keeps the full name.
- `sdmap query` and `sdmap diagram sequence` show aspects round code that
  itself intercepts, such as an `@ExceptionHandler` method, with what they
  do. A code that the view names by itself is no longer named twice in its
  frame.
- `sdmap diagram sequence` and `sdmap query` show what a method does after a
  call that an aspect keeps from returning, or whose exception it catches,
  as it runs: not at all, always, or as possible (`if intercepting code lets
  it run`).

### Added

- `sdmap query impact ELEMENT`: for a method, a contract (an endpoint, a
  channel, a table …), a class or bean (its methods) or a data type (the
  operations that carry it), every entry from which it can be reached
  (`upstream triggers`) and every table, request and message it sets off
  (`downstream effects`), as two flat lists over the whole map, without a
  depth.
- `sdmap query path FROM TO`: the effects on the way from one element to
  another, the decisions that must hold, numbered and listed in full
  under `conditions`, and the branches that leave the way (`side exits`);
  `[no_path]` says if there is none, and whether there is one the other
  way.
- `--color auto|always|never` for `sdmap query impact` and `path`: ANSI
  colors in the text, by default when standard output is a terminal that
  takes them, as `sdmap help` does.

- The CLI bundles the inferencer `match` (`SdmapSimilarity.Match`), which
  rates how likely two contracts joined by a `matches` link meet at run
  time; it runs only if the configuration lists it.

- The CLI bundles the analyzer `java_io` (`sdmap_java_io`), which finds the
  files and folders that Java code reads and writes.

- `LICENSES/` in the release: the license texts of everything it bundles and
  `DEPENDENCIES.md`, every application in the release with version and
  license.
- `sdmap query family ELEMENT`: the families of data structures that hold a
  class, table or message, each as a matrix of its meanings and the field
  of each structure.
- `sdmap diagram structure ELEMENT --similar`: a structure and those that
  hold the same data side by side, as one Markdown table, proven ones
  first, then estimated ones by value (`~ 0.83`).
- `sdmap query similar` lists the field pairs of proven partners too.

- `sdmap query similar ELEMENT` lists the data structures that hold the same
  data as a class, table or message: those that links prove first, then
  the estimates of the map's inferencers, the highest value first, as
  `~ 0.83` with the field pairs. The map server leaves it to the client.
- The built-in inferencer `similarity` (`sdmap_similarity`): estimates which
  data structures hold the same data, across Java, SQL and protobuf.

- `sdmap diagram structure ENTRY` prints the Mermaid class diagram of the
  data structure of a method (its parameters and result), a class or a
  data type; a method can be named as `Class#method`.
- `sdmap diagram sequence --structures` prints Markdown: the sequence
  diagram, then the class diagram of each data structure its messages
  pass, each once, in the order of the messages.

- `sdmap diagram sequence` shows calls that only prepare a message (with
  the builder of a gRPC message) as one note "Prepare <message>".

- `sdmap build` and `sdmap run` write the query index into the cache, and
  `sdmap query` and `sdmap diagram sequence` answer from it without loading
  the map: on a map of 400,846 elements in about half a second instead of
  25 to 50 seconds. Without the index, or with a damaged one, they read
  the map cache as before.

- `sdmap map-server` opens the query index instead of loading the map, which
  takes milliseconds instead of minutes on a large map; `status` says
  whether the map came from the query index or the map cache.

- `sdmap query views` lists the views of the map, the default first, with
  their layers and abstractions. Bash completion offers the view names
  after `--view`, read from `views.txt` in the cache, or from `sdmap query
  views` before the first build.

- `sdmap build` and `sdmap run` leave unchanged outputs as they are and say so
  (`kept sdmap/map (unchanged)`); `--no-cache` renders them all.

- `sdmap diagram sequence --view NAME`, by default the first view: in a view
  with abstractions, the diagram draws the abstract chain (beans,
  channels, tables and outside services as lifelines; uses of contracts as
  messages, reads of tables included; `opt` and `alt` for their
  conditions; notes for the calls that reach no contract). `--view code` draws every call, as before. The
  JSON answer of `sdmap query chain` has `calls` on methods that offer a
  contract: their calls that reach no contract.

- `sdmap query chain` in a view with abstractions (the default `augmented`)
  shows the chain from contract to contract: a method offering a contract
  as its bean, then the contracts that its code uses, through helpers,
  lambdas and other beans (tables it reads included), each with when it
  happens ("if express()", "if not (…)", "always"), the calls before it
  ("after validate()"), the use it follows ("then, after …") and how the
  chain ends ("no provider in the map"). The JSON answer has the new fields `shown`, `condition`,
  `after`, `then` and `end`. `--view code` keeps the chain of all calls.

- The CLI bundles the analyzer `lognet_grpc` (`sdmap_lognet_grpc`), which
  links the gRPC services that LogNet's starter registers to `grpc`
  contracts.
- The CLI bundles the analyzer `grpc_spring` (`sdmap_grpc_spring`), which
  links the gRPC services and stubs that grpc-spring (`net.devh`) sets up
  to `grpc` contracts.
- The CLI bundles the analyzer `grpc_java` (`sdmap_grpc_java`), which maps
  generated grpc-java code to gRPC methods and links plain grpc-java
  services and clients to `grpc` contracts.
- `sdmap query --view NAME`: a query sees the map in one of its views, as
  the web map shows it (`augmented`, `code` or the configured `views`);
  without `--view`, the first view. In every view only public and
  protected types and members are shown, without synthetic and bridge
  methods; calls through lambdas are followed to what the lambda calls.
  With `--view` naming a view without abstractions (`code`), `entries` also lists the
  public Java API. The `query` object of `--format json` names the view.
  The map server keeps an index per view.

### Removed

- The escript (`mix escript.build`); the release replaces it.
- The option `--max-visibility` of `sdmap query` and `sdmap diagram sequence`:
  SDMap has no visibility levels any more, and queries and diagrams use the
  whole map. `sdmap query show` no longer prints a `visibility` line, and
  the `query` object of `--format json` has no `max_visibility`.

### Changed

- `query chain` and `diagram sequence` go on through `matches` links and
  from written data to the code that a matching `trigger` starts.

- `sdmap` is built as a Mix release instead of an escript
  (`MIX_ENV=prod mix release`, then `_build/prod/rel/sdmap/bin/sdmap`). The
  release brings its own Erlang runtime; `bin/sdmap` is the command line tool
  with the same commands, output and exit codes, and `bin/sdmap-release` is
  the start script that Mix generates. The container image runs the release
  from `/opt/sdmap`; `cli/shell/sdmap.sh` and its completion work as before.
  `sdmap map-server start` starts the server with `bin/sdmap` of the release.
- `sdmap diagram sequence` labels messages and notes with parameter names
  and result, such as `findById(id: long): Optional<Owner>`.

- `sdmap diagram sequence` in a view with abstractions: a message to a
  synchronous listener (`synchronous: true`, such as a Spring event
  listener) and to its channel is a synchronous arrow.

- `sdmap diagram` follows `implements` links like `overrides` links from
  dispatched calls.

- `sdmap query` without `--view` now uses the first view of the map
  (`augmented` for a map with Spring beans) instead of the whole map:
  beans stand in for their classes and methods. Add `--view code` for
  classes and methods.

- `sdmap query chain` follows calls through interfaces and overridable
  methods to their implementations: such steps are marked `(by dispatch)`
  in text and `"dispatch": true` in JSON. `sdmap diagram sequence` shows the
  implementations a call of an extension point may reach as an `alt`
  fragment named after the called method, also if it is only one, and
  says so when the map has none.
- `build`, `run`, `query` and `diagram sequence` read a cached map much
  faster: a cache hit checks the SHA-256 of the cache file instead of
  checking every element against the specification again, and the map is
  stored in Erlang's external term format instead of JSON (on a map of
  253,539 elements, `sdmap query` took 295.5 s and now 13.0 s). The first
  build after the update analyzes again, because the cache format changed.

- `sdmap query` and `sdmap diagram sequence` use the specification's contract
  types: `--type operation`, `channel`, `dataset` or `trigger` in place of
  `http_endpoint`, `remote_endpoint`, `message_channel`, `db_table` and
  `scheduled_job`. Jobs are sequence entries through `handles` links.

### Added

- `sdmap query entries` leaves out the public Java API unless the map
  exposes nothing else, as a library, and then says so on standard error
  (`[java_api]`). `--technology T` lists the contracts of the named
  technologies, `java` included; `--exported` keeps only Java API in
  packages that the module exports. The JSON query has `technologies`
  and `exported`.
- `sdmap map-server start|stop|restart|status`: keeps the map in memory, so
  that `sdmap query` and `sdmap diagram sequence` for the same configuration
  answer in milliseconds; on a map of 253,539 elements, 7 to 60 ms for
  most questions and up to about 220 ms for `find` with a one-letter term,
  against about 13 s without the server. The answers are the same bytes as
  without it; after a change of the configuration or snapshot they are
  marked stale until the new map is built. The server listens on
  127.0.0.1 with a token, `--idle-timeout` and `--max-memory` stop it, and
  `sdmap clean` stops it. The shell function talks to it directly, without
  a container or a BEAM, and starts it as a detached container. With Bash
  completion.

- The CLI bundles the analyzer `flyway` (`sdmap_flyway`), which adds the
  tables and stored routines of an application's Flyway migrations.
- The CLI bundles the analyzer `jpa` (`sdmap_jpa`), which links JPA entities
  to their tables.
- `sdmap query chain ELEMENT [--depth N]`: what happens from a method or a
  contract on, across HTTP operations and message channels to the code on
  the other side, as an indented list or JSON. `sdmap diagram sequence`
  crosses contracts too, and listener methods are entries.

- `sdmap query find|show|links|entries`: small, deterministic answers about
  the built map for people and coding agents, read only from the map cache
  (`[no_map]` if the snapshot is not built yet). Text output with escaped
  control characters, or canonical JSON (`sdmap-query/1`). With Bash
  completion.

- `build`, `run` and `diagram sequence` reuse the map cache when the
  snapshot, configuration and SDMap are unchanged, so they no longer analyze
  the same JARs again; `--no-cache` analyzes in any case. `--verbose` logs
  whether the cache was used and how long each analyzer took.
- `sdmap clean`: removes the outputs, the map cache and the snapshot, only
  what SDMap wrote. With Bash completion.

- `sdmap diagnose map [--output PATH] [--seed N]... [--steps N] [--slowdown N]
  [--browser PATH]`: drives a headless Chromium, Chrome or Edge through the
  UML view of the built web map along repeatable random paths and prints
  frame times. The output holds only numbers and step names, so it can be
  shared from confidential projects. With Bash completion. The container
  image gets Chromium with `--build-arg BROWSER=chromium`. It also prints
  how often the view was redrawn and how many frames were slower than 20 ms.
- `sdmap diagram sequence ENTRY [--depth N] [--max-visibility LEVEL]`: prints
  the Mermaid sequence diagram of one entry point or method, built offline
  from the snapshot, without writing outputs; with Bash completion.
- Initial project skeleton.
- Commands `acquire`, `build`, `version` and `help`, with documented exit
  codes and one-line diagnostics on standard error.
- Bundles the `jar` connector and analyzer, the `spring` analyzer and the
  `webmap` output.
- Packaged as an escript (`mix escript.build`).
- Container image definition (`Dockerfile` in the repository root) with an
  Alpine base (default) and a Debian base (`--build-arg BASE=debian`); CI
  checks that both build the same map as the escript.
- Bash function `sdmap` in `cli/shell/sdmap.sh` to run the container image like
  an installed command; `sdmap update` updates it from the repository.
- Command `run`: acquire, then build, in one go. The build does not run if
  acquire does nothing; failing single sources do not stop it. The exit code
  is the higher one of the two steps.
- Bash completion of `sdmap` in `cli/shell/sdmap-completion.sh` (commands,
  options and `.json` files after `--config`); `cli/shell/sdmap.sh` loads it,
  so `sdmap update` reloads it together with the function.
- `sdmap update` prints one line per step and shows the output of git and the
  image build only for a step that fails; `-v` or `--verbose` shows all of
  it. Bash completion of its options.
- Command `update` in the CLI, which does nothing but print a hint (exit
  code 2): the shell function `sdmap` handles `sdmap update` itself; with the
  escript, define your own alias or function.
- Bundles the `mermaid` output.
- Bundles the `json` output.
- Bundles the `sdmap` connector and analyzer.
- The configuration no longer needs to list analyzers; `jar`, `spring` and
  `sdmap` start on their own when they apply.

### Changed

- `sdmap help` is a short overview: the commands in groups, one line each,
  and the exit codes. `sdmap help COMMAND` and `sdmap COMMAND --help` (or `-h`)
  print the usage, description, options with their defaults, and examples
  of one command. The help is as wide as the terminal (paragraphs at most
  100 columns); without a terminal it is 80 columns wide, or `COLUMNS`. In
  a terminal it uses a few standard ANSI colors, unless `NO_COLOR` is set
  or `TERM` is `dumb`. Bash completion offers `sdmap help COMMAND` and
  `--help`.
- A usage error prints the error, the usage of the command and where to
  find its help, instead of the whole help.

### Fixed

- `diagram sequence` in the code view shows a call of a Feign client method
  as a call also at the last level of `--depth`, not as an alternative
  without implementation.
- `sdmap` writes UTF-8 in any locale; with a locale that is not UTF-8, the
  release wrote characters such as `…` and `→` as `\x{…}` escapes.

- `--help` after a command (such as `sdmap build --help`) no longer runs the
  command.
