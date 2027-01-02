<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: Apache-2.0
-->

# Changelog

All notable changes to `sdmap_sdk` are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- `SdmapSdk.Catalog`: reads a catalog of constructs, and tells what of the code the map leaves
  out, once for each construct.
- `SdmapSdk.ClassName.last/1` and `within/2`: the name of a class without its package, and within
  one. `short/1` also leaves out the file or library before a `::`, as in
  `src/app/owner.ts::Owner`.
- `SdmapSdk.Connector.file_item/3`, `regular_file/2`, `revision/1` and `check_revision/4`: the
  steps that connectors of files share, which are the item of a whole file, the size of a file
  that no symbolic link leads to, the revision of several items, and the check of a pinned
  revision.
- An analyzer may add `transaction` to a `calls` link of another one (`"calls.transaction"`).
- `ControlFlow.numbered/1`: the nodes that may run, each with the number by which edges,
  regions and values name it. The place in the list of `ControlFlow.nodes/1` is another one
  where the flow has nodes that never run.
- The choices of `SdmapSdk.Link` take for a text also the constant of a caller that leads to it
  (`given`), as well as the call that makes it.
- An output may implement `render_after/3`: it renders like `render/2`, gets what it kept at
  its last rendering, and gives what to keep for the next one. SDMap keeps that in its cache.
- `Link.possible?/1` tells whether what a link stands for only possibly holds.
- The input of an analyzer has the function `keep`: it gives what a step returned for the
  same key in an earlier build, such as all that one of several applications gives.
  `Analyzer.keep_nothing/2`, the default, calls the function each time.
- The input of an analyzer has the function `apart`: it runs a step that needs much
  memory in a process of its own, and shares its result. `Analyzer.in_place/1`, the
  default, calls the function where it is.
- `SdmapSdk.Parallel.map/4`, `map_with/3` and `chunks/1` work on many small items in
  chunks, in processes that get the data that they all need only once.
- `SdmapSdk.Parallel.async/2` takes whether the work runs beside the calling process or
  only once `await/1` asks for it.
- `SdmapSdk.Analyzer.map_nested/6` takes a function that prepares, once in each
  process, what the calls for all items need, as `SdmapSdk.Parallel.with_workers/3`
  does with its option `prepare`; its option `workers` sets the number of processes.
- `Ui.diagnostic/3` takes `:library`, the library whose effects are not known.
- An analyzer that provides `"calls.persists"` may give a `calls` link of another
  analyzer once more with the attribute `persists`.
- `SdmapSdk.Cli.operation/5` makes the operation of a command.
- `SdmapSdk.Options` checks the options of a plugin, `SdmapSdk.Connector.digest/1` gives
  the digest of a file, and `SdmapSdk.Http.namespaces/1` the namespaces of the HTTP
  operations of each source.
- `SdmapSdk.Grpc.operation/5` makes the operation of a gRPC method, `linked/2` tells
  which methods are already linked to one, and `carries_of_new/3` gives the messages
  of new operations.
- The choice of a place of `SdmapSdk.Link.put_places/2` may name the calls that make
  its texts (`made_at`).
- `SdmapSdk.Aspect.Index.handled/1`, `error_handler?/1` and `on_failure?/1` tell
  which errors the code of a link handles, and whether it runs only on failure.
- `SdmapSdk.Aspect.Index.among/2` tells which of the code that intercepts one
  place has an order that nothing tells, and of which only one runs;
  `among_text/1` says it in words. `outside_in/1` puts the handlers of an
  error outside of what else is at their stage.
- `SdmapSdk.Aspect.framework_interceptors/3` takes `of` for an interceptor that a
  framework provides once for each type, and `SdmapSdk.Aspect.provided?/1` tells
  such interceptors. `SdmapSdk.Aspect.Index` says what intercepts them.
- A place of `SdmapSdk.Link.put_places/2` may have a choice
  (`t:SdmapSdk.Link.choice/0`): the call takes one of several texts each time
  it runs, and only some of them lead to the link. `put_places/2` and
  `join_places/2` write the `choices` of a link.
- `SdmapSdk.Connector.detect/1`, optional: whether a project folder holds a
  source of the connector's type, with a name for the project and the
  options of the source.
- `SdmapSdk.Grpc.asynchronous?/1`: whether a call of a stub goes on before the
  answer is there. `SdmapSdk.Link.join_places/2` keeps `synchronous: false`
  where all the links have it.
- `SdmapSdk.Parallel.with_workers/2`: maps several lists on processes that
  stay the same and copy the data that they all need only once.
- The input of an output (`SdmapSdk.Output.Input`) has `shared`: whether
  processes can read the elements, links and call targets without a copy of
  their own. It is `false` from a core that does not give it.
- `SdmapSdk.Link.put_places/2` and `join_places/2` write the `lines` and
  `nodes` of a link from the places where it was found.
- `SdmapSdk.ControlFlow`: which nodes of a `control_flow` never run,
  as no way leads to them (`unreached/1`), which would not even if an aspect caught the exception
  of a call (`never/1`), and which may (`nodes/1`).
- An output may implement `update_sources/3`: it gives the files that change
  when only the snapshots of the sources are new, and SDMap keeps the
  others. Outputs without it are rendered whole, as before.
- `SdmapSdk.ClassName`: the names of classes as they are shown, `short/1`
  without packages and `dotted/1` with them. Nested classes are joined by
  dots; a `$` at the beginning or the end of a name stays.
- A dialect may implement `prepare/1`: it builds once what it needs of the
  map for every document and finds it in the context's `prepared`. A base
  analyzer calls `SdmapSdk.Dialect.prepare/2` before its first document;
  dialects without it work as before.
- `SdmapSdk.Parallel`: a plugin works on several items at the same time, or
  beside its other work, and an error reaches it as if it had done the work
  itself: always that of the first item that failed, and without a crash
  report in the log.
- `SdmapSdk.Aspect.Index` reads links with `scope.objects`: they stand for
  their method. Whether they hold for a call is up to the reader.
- The input of an output (`SdmapSdk.Output.Input`) has `call_targets`: what
  the calls of the map run, found once by the core. It is opaque, and `nil`
  from a core that does not give it.
- `SdmapSdk.Aspect.Index.runs/1`: whether the code that intercepts a place,
  and the place itself, runs surely, possibly or never, by the new option
  `proceeds` of `SdmapSdk.Aspect.intercepts/3`.
- `SdmapSdk.Grpc.names/1`: the attributes `short_name` and `shown_in` of a
  gRPC operation. The service components have `shown_in`, too.
- An enrichment may set the attribute `stored_as` of a `unit` that has it
  already, since several databases may hold the objects of a class.
- An enrichment may add to the attribute `containers` of an `artifact` or
  `library`, so that each analyzer says what the generic types of its own
  technology hold (`SdmapSdk.Containers`).
- A connector may say how to read the files of its source
  (`SdmapSdk.Connector.file_reader/1`, optional), such as the entries of
  an archive, and an analyzer reads a file by its source and `path`
  through `SdmapSdk.Analyzer.file_reader/2`, without knowing how the
  source packs it. Existing connectors keep working: their files are items.
- `SdmapSdk.Acquisition`: a connector may return, instead of its items
  alone, also the parts of its source, each with a type and items of its
  own, and warnings. Existing connectors keep working.
- An enrichment may add to the attribute `steps` of a `function` that
  another analyzer found, so that each analyzer marks the steps of its
  own technology (`SdmapSdk.Steps`).
- An enrichment may add to the attribute `graph` of a `dataset` that
  another analyzer found; SDMap joins what both say (`SdmapSdk.Graph`).

- `progress` in `SdmapSdk.Analyzer.Input`: an analyzer may call it with the
  items done, their total and their unit, so that SDMap can show a progress
  bar. Its result must not depend on the call. By default it does nothing
  (`SdmapSdk.Analyzer.no_progress/3`), so existing analyzers keep working.
- `nested` in `SdmapSdk.Analyzer.Input`: for work inside one item of
  `progress`, such as the classes of one source, it returns a progress
  function for a bar under the analyzer's own. By default the functions
  it returns do nothing (`SdmapSdk.Analyzer.no_nested/1`).
- `SdmapSdk.Analyzer.map_nested/5`: maps a function over items, such as
  sources, reports them to `progress` and gives each call the input with
  the item's `nested` progress.
- `progress` in `SdmapSdk.Output.Input`, with the rules of the analyzers'
  `progress`, so that an output can report how far its rendering has got.

- `SdmapSdk.Ui.script_address/2`: the address `script <name> in <file>` of
  an interaction whose function a script of the page itself declares.
- Optional dialect callback `expand/2` and `SdmapSdk.Dialect.expand/3`: a
  dialect may rebuild a document's tree as its template engine does
  before the dialects analyze it, such as by putting a fragment in place
  of its call.
- Optional dialect callback `self_closing?/2` and
  `SdmapSdk.Dialect.self_closing?/4`: whether a template engine reads a
  document with `/>` closing every element, so that the base analyzer
  parses it that way. It gets the document's key and the context (with
  the dialect's options and what earlier analyzers found).
- `SdmapSdk.Dialect.Presents` has `object_errors` and `SdmapSdk.Ui.presents/3`
  the option `:object_errors` (`"all"` or `"global"`): a node shows the
  validation errors of the object as a whole. Joined links keep `"all"`,
  which includes the global ones.
- `SdmapSdk.Dialect.Mark` has `dynamic_text`: a dialect says that a node's
  text in the markup is built at run time and is no label; `label` then
  holds its constant part, if any.

- `SdmapSdk.Aspect.Index.outgoing/2`: the code that a call leaving along a
  `requests` or `publishes` link passes, outside in: what intercepts the
  clients the link names (`clients`), then what intercepts its contract
  with `side: out` (rule 7).
- `SdmapSdk.Analyzer.Input` has the new field `analyzers`: the types of the
  analyzers of the build (known and not excluded by the configuration).
  An analyzer that marks code of another language leaves what that
  language's analyzer reports to it, such as `script_not_analyzed` to
  `js`.
- `SdmapSdk.Ui.script_address/1`: the address of a
  `web` interaction that a script handles in the browser, such as
  `script confirmDelete`.
- `SdmapSdk.Ui.offers/3` takes `:hints` (`event`, `target`, `swap`: how the
  element starts the interaction) and `:heuristic`, as attributes of the
  link. `SdmapSdk.Dialect.Offer` and `SdmapSdk.Dialect.Address` have the new
  field `hints`, and `SdmapSdk.Dialect.Address` the field `offer` (`false`
  for a request that no human starts, which is only requested).

- Dialects can describe information: `SdmapSdk.Dialect.Result` has the new
  fields `presents` (`SdmapSdk.Dialect.Presents`: a node shows, edits or
  shows the errors of fields of a class) and `carries`
  (`SdmapSdk.Dialect.Carries`: the interactions of a node carry a class).
  `SdmapSdk.Ui.presents/3` and `SdmapSdk.Ui.carries/3` build the links, and
  `SdmapSdk.Ui.join_information/1` joins those of the same ends.
- `SdmapSdk.Aspect.Index.lifecycle/2`: the callbacks that run where a
  `reads` or `writes` link with `lifecycle` accesses data, before and
  after the access; the access map takes `mapped_by` for it.
- `SdmapSdk.Aspect.intercepts/3` takes a list of events (sorted without
  duplicates; one event stays a name), and `SdmapSdk.Aspect.events/1`
  reads the events of a link in either form.
- `SdmapSdk.Aspect.Index`: an `intercepts` link with `mechanism: callback`
  to a class stands for the objects of the class, not its methods:
  `places/2` gives the class, `interceptors/2` and `resolve/2` give the
  callbacks of a class, and methods of the class do not get them.
- Dialects can describe shared parts: `SdmapSdk.Dialect.Result` has the new
  fields `fragments` (`SdmapSdk.Dialect.Fragment`: a node defines a part by
  name), `includes` (`SdmapSdk.Dialect.Include`: a node shows a fragment of
  a document) and `fragment_document` (the document only defines
  fragments and is no screen of its own, such as a layout).
- `SdmapSdk.Dialect.Document` has the new fields `key` (the document's key,
  as for its screen) and `read` (reads another file of the same artifact
  through the base analyzer, such as a message bundle). A dialect reads
  files only through it.

- An `SdmapSdk.Enrichment` may add entries to the attribute `diagnostics`
  of a screen or area that has it already; SDMap joins them without repeats
  and sorted. `SdmapSdk.Ui.contribute/4` turns the diagnostics an existing
  element does not have yet into such an enrichment instead of a
  conflict.
- `SdmapSdk.Grpc.intercept_call/3`: the id of an interceptor class's
  `interceptCall` method, server or client, where the map holds it.
- Run order and shared reading of cross-cutting behaviour in
  `SdmapSdk.Aspect.Index`: `resolve/2` answers the backward question
  through an `access` (element, `intercepts` links to an id, what
  represents an id) for readers that do not hold the whole map, exactly
  as `interceptors/2` does; `stage/1`, `outside_in/1` (by stage, then
  `order`, then the code's id) and `passes?/3` (a call within one class
  does not pass a proxy). The option `stage` of
  `SdmapSdk.Aspect.intercepts/3`.
- `SdmapSdk.Dialect`, the behaviour of dialects: hooks that run inside the
  analyzer of their base language (such as Thymeleaf or htmx inside
  `html`, later React or Vue inside `js`). A dialect gets the whole parsed
  document (`SdmapSdk.Dialect.Document`, its tree abstract to the SDK) and,
  read-only, what earlier analyzers found (`SdmapSdk.Dialect.Context`), and
  returns a `SdmapSdk.Dialect.Result`: offers, addresses, bindings, marks
  and diagnostics per node, enrichments of earlier elements, and
  warnings. It claims attribute prefixes such as `th:`; `order/1` puts
  dialects in a fixed order by type and reports overlapping prefixes,
  and `run/3` runs the
  dialects of a document's language and isolates failing ones.
  `SdmapSdk.Analyzer.Input` has `dialects` for analyzers that host them.
- `SdmapSdk.Ui`: the elements `screen`, `area`, `ui_element` and
  `interaction` and the links `offers`, `includes` and `leads_to` of the
  specification's user interfaces, with their keys (`local_name/2`,
  `siblings/1`, `child_key/2`), attributes (`ui/1`, `outcomes/1`,
  `embedded_code/1`, `diagnostics/1`) and orders, so that every analyzer
  arrives at the same ids. `contribute/4` leaves out what the map already
  has, merges what one contribution has twice, and turns what is new about
  an existing element into enrichments.
- `SdmapSdk.Aspect.Index`: where cross-cutting behaviour runs, forward (the
  methods or contract an `intercepts` link stands for, `places/2`) and
  backward (the links that apply to a method or contract,
  `interceptors/2`), with the link attribute `scope` (`represented_by`
  and `methods`; `counts?/2` tells whether a method counts under
  `scope.methods`); and the option `scope` of
  `SdmapSdk.Aspect.intercepts/3`.

- `SdmapSdk.Aspect`: the components of interceptors that frameworks provide
  (`framework_interceptors/3`, below the component `aspects` of an
  artifact) and `intercepts` links with the attributes of cross-cutting
  behaviour (`intercepts/3`).
- `SdmapSdk.Aspect.Index.at_steps/2` gives what intercepts the steps of a
  method (`scope.nodes`), and `at_steps?/1` tells such a link.
  `interceptors/2` and `resolve/2` leave out the links that do not stand
  for the execution of the method too (`execution?/1`).

### Changed

- `SdmapSdk.ClassName.short/1` keeps the last module before a type with parentheses, as Elixir writes
  one: `Order.t()` for `Shop.Sales.Order.t()`.
- `SdmapSdk.Analyzer.map_nested/5` copies the input once for each scheduler instead of
  once for each item.
- An enrichment may add `diagnostics` to an element of any type.
- `SdmapSdk.ControlFlow.unreached/1` does not search a flow where each node
  has a way from an earlier one. The result stays the same.
- `SdmapSdk.Grpc.representative/2` takes what `representatives/2` found in one
  pass over the elements and links, instead of searching the links itself
  (`representative/3`).
- `SdmapSdk.ClassName.short/1` and `dotted/1` read names in ASCII without a
  regular expression, in a small part of the time. The result stays the same.
- Kinds of facts in `provides/0` and `reads/0` name the new element
  types, such as `function.spring` instead of `method.spring` (see the
  changelog of the specification).

- `SdmapSdk.Analyzer.map_nested/5` works on more than one item at the
  same time, each in a process of its own, and still reports and returns
  them in order. `applies?/1` should look only at what the analyzer
  reads, since analyzers that read nothing the others provide are asked
  and run at the same time.
- Breaking: analyzers declare what they `provides/0` and `reads/0`
  (element types, link types, optionally with the technology of their
  contracts such as `requests:grpc`, and `type.name` for what enrichments
  add), and optionally what they `fills/0` as a fallback. SDMap orders
  them by these declarations. `runs_after/0`, which named other
  analyzers, is gone.
- Renamed the Mix application `sdm_sdk` to `sdmap_sdk` and its modules from
  `SdmSdk` to `SdmapSdk`.

- Renamed from SDM to SDMap: the setup and aspects elements have
  `framework: "sdmap"` (`SdmapSdk.Setup`, `SdmapSdk.Aspect`).

- `SdmapSdk.Ui.siblings/1` names repeated siblings as the specification
  now says: the first keeps its local name, each later one gets its
  number among the siblings of that name, from 2 (`button save (2)`),
  instead of its rank among all siblings of its kind (`button 3`). Keys,
  and so ids, of such elements change.
- `SdmapSdk.Grpc.intercepts/5` takes the code that runs (`from:`, such as
  the method `SdmapSdk.Grpc.intercept_call/3` finds) and sets
  `mechanism: pipeline`, `phase: around` and `binding` (`global` or
  `registration`) on every link.
- `SdmapSdk.Aspect.Index.interceptors/2` gives links from the outside in
  (`outside_in/1`) instead of by `SdmapSdk.Link.sort_key/1`.
- `SdmapSdk.Grpc.intercepts/5` links carry `stage: transport`.
- `SdmapSdk.Inference` documents the kind `match` (two elements).

### Removed

- `SdmapSdk.Element` has no `visibility` and `SdmapSdk.Output.Input` no
  `visibility_levels`: SDMap has no visibility levels any more, and an
  output gets every element.

### Added

- `SdmapSdk.Output.Input` has `inferencers`: the map's inferencers with
  version and status, or `nil` if the configuration lists none, so that an
  output can tell a map without estimates from one where none were found.

- `SdmapSdk.Inferencer`, the behaviour of plugins that estimate, after the
  analyzers, what the sources do not say for certain, and
  `SdmapSdk.Inference`, an estimate with its kind, elements, value (0 to
  100), method and model. `SdmapSdk.Output.Input` gets the map's
  `inferences`.
- `SdmapSdk.Grpc.data_type_key/1` and `carries/4`: the key of a message's
  `data_type` and the `carries` links of a new operation to its request
  and response messages.
- `SdmapSdk.Grpc.interceptor/5` and `interceptor_key/2`: an interceptor as a
  setup thing (kind `interceptor`, `side`), and `intercepts/5`: its
  `intercepts` link to a service or channel, with `global`, `order` and
  `heuristic`. `channel_key/2` gives a channel's key, and
  `representative/3` the bean of a class (or the class).
- `SdmapSdk.Grpc`: the gRPC service components that the specification
  defines (`services/4`, `service_key/1`), so that every analyzer that
  links gRPC services builds them the same way. A service component
  represents the bean of its class (the component that represents the
  class), else the class.
- `SdmapSdk.Setup`: the setup of an artifact and of a technology and the
  things it builds (`things/5`, `key/1`), with fixed keys, so that every
  analyzer arrives at the same ids. `SdmapSdk.Grpc.setup/4`, `server/4`,
  `channel/5` and `channel_members/2` build gRPC's servers and channels
  with it; targets lose user info, query and fragment.
- Optional analyzer callback `runs_after/0`: analyzers that should run
  before this one if they run at all, without being required.

- Initial project skeleton.
- Plugin behaviours 0.1.0 (draft): `SdmapSdk.Connector`, `SdmapSdk.Analyzer` and
  `SdmapSdk.Output`, with the data structs `SdmapSdk.Element`, `SdmapSdk.Link`,
  `SdmapSdk.Source`, `SdmapSdk.Item` and `SdmapSdk.Diagnostic`.
- `SdmapSdk.compatible?/2` checks whether a plugin's SDK version fits.
- Items of `SdmapSdk.Analyzer.SnapshotSource` also carry `origin` and
  `revision`.
- Analyzers can add layers and new attributes to elements of earlier
  analyzers: `SdmapSdk.Enrichment` and the field `enrichments` of
  `SdmapSdk.Analyzer.Contribution` (empty by default, so existing analyzers
  are unaffected).
- Analyzers may set the `visibility` of an element they create, for example
  one taken over from a referenced map; SDMap keeps the more restrictive of it
  and the source's level.
- `SdmapSdk.Output.Input` carries the map's `analyzers` with their version and
  status (empty by default, so existing outputs are unaffected).
- Optional analyzer callback `applies?/1`: an analyzer that the
  configuration does not list runs when it returns `true`.
- `SdmapSdk.Output.Input` carries `views`: the views an output may offer,
  with their layers and abstractions resolved (empty by default, so
  existing outputs are unaffected).

### Fixed

- `Link.put_places/3` and `Link.join_places/2` count a text once that several calls make, or
  that one of several links tells and another does not. The link was left out as not valid.
- `SdmapSdk.Aspect.Index`: code that intercepts a method `after_throwing` runs for certain
  where the method always ends with an error (`always` of its `errors`).
- `SdmapSdk.Aspect.Index` leaves out a handler for a method that none of its
  errors come out of (`errors` of a function), and says `runs: always` of the
  handler that surely gets the error.
- `SdmapSdk.Aspect.Index.lifecycle/2` says `runs: possible` of a callback at only one
  of the events `persist` and `update` where the access may do either, and
  `among/2` tells that one of the two runs for a single object.
- `SdmapSdk.Grpc.carries/4` gives one link with `role: both` for a message
  that an operation takes and gives. Before, the core kept only the request.
- `SdmapSdk.Aspect.Index`: a link to a component, such as from a gRPC
  interceptor to a service, no longer stands for the constructors of its class.
