<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# SDMap command line interface (`sdmap_cli`)

The `sdmap` command line tool.

Status: early development. Packaged as a Mix release with its own Erlang
runtime: `bin/sdmap` in the release is the command line tool.

## Build

Build from a full clone of the repository: `core/`, `libs/` and `plugins/…` next to
this folder are path dependencies, so `cli/` alone does not build.

```sh
cd cli
mix local.hex --force            # once per machine; Mix needs Hex
MIX_ENV=prod mix deps.get
MIX_ENV=prod mix release         # writes _build/prod/rel/sdmap, run bin/sdmap in it
```

Both Mix commands need `MIX_ENV=prod`; without it the second one checks the
`dev` environment instead.

Alternatively, build the container image from the repository root (see the
[`Dockerfile`](../Dockerfile)); Alpine is the default base, and
`--build-arg BASE=debian` selects Debian:

```sh
docker build -t sdmap .
docker run --rm -v "$PWD":/work sdmap build --config sdmap.json
```

On hosts with SELinux enforcing, mount the folder with `:Z`
(`-v "$PWD":/work:Z`); otherwise reading the configuration fails with
"permission denied".

## Commands

`sdmap help` prints this overview, as wide as the terminal:

```text
sdmap builds a map of a software release from its sources.

Usage: sdmap <command> [options]

Set up
  init       Choose how the shell function runs SDMap
  add        Make a folder a project of SDMap
  ls         List the maps

Build the map
  acquire    Read the configured sources into the snapshot
  build      Build the map and its outputs from the snapshot, offline
  run        Acquire, then build
  clean      Remove the outputs, the map cache and the snapshot

Use the map
  open       Open the web map of a map in the browser
  query      Query the built map: find, links, chain, impact, path and more
  diagram    Print Mermaid sequence diagrams and data structures
  server     Keep the maps in memory, so that query and diagram answer at once

Check and maintain
  diagnose   Measure how smoothly the UML view of the web map runs
  update     Update sdmap (only in the shell function of cli/shell/sdmap.sh)
  version    Print the version
  help       Print this help, or the help of one command

Exit codes
  0   Done; warnings may have been printed
  1   Done, but with errors; the rest was still processed
  2   Nothing was done: wrong usage, invalid configuration, missing snapshot
  3   server status: the server does not run

acquire, build, run, clean and open work on the maps they name, which sdmap ls
lists, or on all with --all; query and diagram ask all maps, or those of --map,
wherever they run, as does the one server that keeps them in memory. --config
FILE takes a configuration file instead. Run sdmap help <command> for its usage
and options.
```

`sdmap help COMMAND` or `sdmap COMMAND --help` prints the usage, description and
options of one command. In a terminal the help is colored, unless `NO_COLOR`
is set or `TERM` is `dumb`; without a terminal it is plain text, 80 columns
wide or as wide as `COLUMNS`. A usage error prints the error, the usage of the
command and where to find its help.

Each map is a project of SDMap, named by `sdmap add`, and `sdmap ls` lists
them. `acquire`, `build`, `run`, `clean` and `open` work on the maps they
name, from any directory, or on all of them with `--all`; without names they
do nothing, even in a project folder. With several maps, each gets a line
`== NAME` on standard error, one after the other, and the exit code is the
highest. `query` and `diagram` ask all maps, or only those of `--map NAME`
(repeatable), wherever they run, and so does the one `server` of the user
that keeps them in memory. `--config FILE` takes a configuration file instead, for
example in a pipeline; SDMap no longer looks for `sdmap.json` by itself. The
format of a configuration is described in the specification's
[configuration.md](../spec/docs/configuration.md).

`sdmap open MAP` opens the web map of a map in the browser: the program
that `$BROWSER` names (a list separated by colons), else `open` on macOS,
else `xdg-open`; with `--print`, or without such a program, it prints the
path of its `index.html`. The shell function asks the container for the path
and opens it on your machine.

### Projects and their folders

`sdmap add [FOLDER]` makes a folder a project: it takes over an
`sdmap.json` there, or the sources given with `--source TYPE:PATH`, or else what
the connectors find there (`c:SdmapSdk.Connector.detect/1`), such as a
Maven project or a built OTP release, and names the project after it or
the folder (`--name` picks another). `sdmap init --engine
podman|docker|native` notes how the shell function runs SDMap
(`SdmapCli.Setup`).

A project of SDMap has its configuration in `projects/<name>.json` of the
configuration folder, and its folder in `config.json` there, as the
specification's user configuration (`SdmapCli.Project`):

```json
{"config_version": "0.1.0", "projects": [{"name": "shop", "path": "/home/dev/src/shop"}]}
```

Its paths are relative to that folder, and `snapshot` and the `path` of
outputs may be left out. SDMap then keeps the project's files in the user's
folders, after the XDG Base Directory Specification (`SdmapCli.Dirs`); a
variable counts when it holds an absolute path:

| What | Linux | macOS |
|---|---|---|
| Configurations | `$XDG_CONFIG_HOME/sdmap`, `~/.config/sdmap` | the same |
| Snapshot | `$XDG_STATE_HOME/sdmap/<name>/snapshot`, `~/.local/state/…` | `~/Library/Application Support/sdmap/<name>/snapshot` |
| Map cache, query index | `$XDG_CACHE_HOME/sdmap/<name>`, `~/.cache/…` | `~/Library/Caches/sdmap/<name>` |
| Outputs without a path | `$XDG_DATA_HOME/sdmap/<name>/<type>`, `~/.local/share/…` | `~/Library/Application Support/sdmap/<name>/<type>` |
| `server.log` | `$XDG_STATE_HOME/sdmap`, `~/.local/state/…` | `~/Library/Logs/sdmap` |
| `server.state` | `$XDG_RUNTIME_DIR/sdmap` if only you can enter it, else as `server.log`; as `server.log` in the container of the shell function | `$TMPDIR/sdmap` |

What the configuration names stays in the project folder, such as a
`frozen` snapshot kept with the release. `sdmap clean` removes the
project's files from these folders. A configuration given with `--config`
keeps everything in its own folder, the server's files in the map cache.

`run` does acquire and then build, as two separate steps: the build still
reads only the snapshot. If acquire does nothing (exit code 2), the build
does not run. If single sources fail, the build runs with their previous
snapshot entries and the errors are reported. `run` exits with the higher
exit code of the two steps.

`acquire`, `build` and `run` write each step as a line on standard error,
as `cargo` does; standard output stays empty. Each warning or error is
printed as soon as it is known, for example when the analyzer that found it
is done:

```text
    Acquired 1 source in 0.2 s

warning[unknown_naming_strategy] the naming strategy PhysicalNamingStrategySnakeCaseImpl is not known; table names follow the next source

    Analyzed 6 analyzers in 1.5 s
       Built map Spring PetClinic, 495 elements, 362 links in 0.1 s
       Wrote sdmap/map, sdmap/mermaid, sdmap/json in 0.5 s

    Finished in 2.7 s, 1 warning
```

In a terminal, and without `--verbose`, a progress display below these
lines shows the running step with a bar, and the running analyzer's own
bar if it reports one; it disappears at the end. A cache hit says
`Reused cached map … (snapshot unchanged)`, unchanged outputs `Kept …
(unchanged)`, and a source that failed `Acquired 2 of 3 sources …;
messaging kept from the last snapshot`. Warnings name Java classes without
their package and say where they come from only with `--details`; errors
always say where. `--details` also writes a line per source and per
analyzer. Logs of `--verbose` go to standard error too.

`build`, `run` and `diagram sequence` keep what the analyzers found in the
map cache (`cache` in the configuration, default `sdmap/cache`) and reuse it
while the snapshot, the configuration and SDMap itself are unchanged: then
the JARs are not analyzed again, and the result is the same. A refreshed
acquire of an unchanged JAR keeps the cache valid, because only the
retrieval time changes. With `--verbose`, the log says whether the cache was
used and how long each analyzer and each step of a cache hit took. A map is checked
against the specification before it is cached; a cache hit checks only the
SHA-256 the cache file carries, not every element again; the file is in
Erlang's external term format and is never loaded as code. A cache file that
cannot be used (damaged, truncated, from another SDMap version) is reported
as warning `[invalid_cache]` and the JARs are analyzed again.

`build` and `run` also write the **query index** into the cache
(`index-<id>/`): the map and each of its views, projected and indexed
once, in files from which `query` and `diagram sequence` read only the
rows a question needs. On a map of 400,846 elements, a query or diagram
then takes about half a second, most of it the start of `sdmap`, instead of
25 to 50 seconds. The index of a map of 96,161 elements with two views
takes about 18 seconds to write on four cores and 505 MB of disk. The index
is written once per map and views; a query without it, or with a damaged one
(`[invalid_cache]`), reads the map cache as before.

`build` and `run` also remember in the cache which files each output wrote,
with their SHA-256. If an output would get the same map, configuration,
views and SDMap code again, and its directory still holds exactly those
files, it is not rendered again: the build reports it as
`kept sdmap/map (unchanged)` and leaves the directory as it is. A file
changed, removed or added by hand renders the output again. Reading an
unchanged source again (`run`, `acquire`) gives a new snapshot of the same
content: then only the files that name the snapshot are written, such as
`map.json`, and the others stay as they are.

`clean` removes what SDMap wrote: every output directory that carries SDMap's
marker file `.sdmap-output` (one without it is reported as `[not_removed]`
and kept, exit code 1), the cache's own files, and the snapshot's manifest
and blobs, including those of `frozen` sources, which the next acquire then
reads anew. Folders that become empty are
removed up to the folder of the configuration; the sources themselves are
never touched. It prints what it removed.

`query` answers small questions about the built map, for people and for
coding agents that should not read a whole map. It reads the map **only
from the map cache** and never analyzes: if `build` or `run` has not built
the current snapshot yet, it fails at once with `[no_map]` (exit code 2).

It asks every map, or only those named with `--map NAME` (repeatable),
wherever it runs; a map that is not built yet is skipped and named on
standard error. A list (`find`, `entries`, `views`, `complete`) gives the
results of each map under a line with its name, indented, and `--limit`
holds for each map; with one map the name line is left out. A question
about one element (`show`, `links`, `chain`, `impact`, `path` and the
others) is answered by the one map that has it, under its name; if several
maps have it, the error names them (`[ambiguous_element]`): pick one with
`--map`. `--config FILE` asks only the map of that file and does not go
with `--map`.

`chain`, `impact` and `path` follow a flow into the other maps of the user:
where it leaves its map through a request or a message that another map
offers or listens to (see "Contracts across maps" in the specification),
a line `→ map NAME: CONTRACT` follows, and under it what happens there,
indented. `--map` only picks where the question starts. A request that
several maps offer is preceded by `→ one of: map a | map b`, and each is
followed; a message reaches them all. `(possible)` marks contracts that
only may meet, such as an address without the name of a service;
`(already above, not repeated)` a place the flow reached before;
`(cut: more maps)` the bound of 16 maps one after the other; `(no provider
among the maps)` a request no map offers, `(no listener among the maps)` a
message no map receives. Written tables say `(other
maps not checked)`: data shared between applications is not followed.
If the two elements of `path` lie in two maps, it finds the way between
them: the path within each map, from where the flow enters to the
contract it leaves through (`← leaves the map`). If both lie in one map
and no way leads there within it, `path` looks for one that leaves the
map and comes back. Where several maps have an element, `--from-map` and
`--to-map` name the map of `FROM` and of `TO`. A `FROM` that is itself
a contract the flow leaves through, such as a request, goes on where it
is met. `--no-cross` stays in the map of the element.
The pairs of contracts are kept in `across.bin` in the cache folder;
`run`, `build` and `clean` renew it, and a query checks that it fits the
maps it was found for.

The web maps of the user's maps are linked the same way: `run`, `build`
and `clean` write beside each web map's folder `<folder>.across.js`
(such as `webmap.across.js` in the map's data folder), with the relative
paths of the other maps' web maps, for each contract that leaves a
map the code that offers it in the others, and for each contract a map
offers the contracts of other maps that come to it. The page reads it and zooms
from a call into the activity of the other map. Where the flows of a map
go on in no other, and for a map of `--config`, the file is empty; it
lies beside the folder, not in it, so that each map's outputs stay its
own.

Their Mermaid diagrams too: beside each Mermaid output's folder,
`<folder>.across.md` lists for each sequence diagram whose flow leaves
the map, however deep and also through what code of the same map takes
on, the contracts it leaves through (`(conditional)` where only
some ways through the code reach one, `(possible)` where the flow only may), each with links to the diagrams of the other maps that start
where it goes on (`one of:` where several maps offer a request, `each
of:` where several hear a message, `(possible)`, or `(no provider among
the maps)`, for a message `(no listener among the maps)`). `sdmap diagram sequence` draws such a flow whole.

- `find TERM`: elements whose key or name contains `TERM`, ignoring case;
  exact matches first, then those that start with it, then the rest.
- `show ELEMENT`: one element with its attributes, its parents and the
  number of its links by type. Of a contract that meets contracts of the
  user's other maps, `across out` names where it goes on (`→ map
  payments: «http» POST /payments/{id}`) and `across in` where it comes
  from (`← map orders: …`), `(possible)` where they only may meet.
- `links ELEMENT`: the elements reached over links, breadth first, up to
  `--depth` steps (1 to 5, default 1); `--direction out` (default) follows
  links from the element, `in` links to it, `both` either way. `(possible)`
  marks a link that may run or not (`runs: possible`). A contract that
  meets contracts of other maps lists them at depth 1 as `meets`, out where
  it goes on and in where it comes from; `chain` follows them further.
- `entries`: the HTTP endpoints, scheduled jobs and message channels the
  system offers and the remote endpoints it requests, each with the methods
  that realize it. The public Java API (`java` contracts: public and
  protected methods of public classes) is listed only if the map has none
  of these, as a library has none; standard error then says so
  (`[java_api]`). `--technology T` (repeatable) lists the contracts of
  these technologies only, `java` included if named; `--exported` keeps
  only Java API in packages that the module descriptor exports.
- `chain ELEMENT`: what happens from a method or a contract on, depth
  first, up to `--depth` steps (1 to 20, default 8): the calls of code
  and the contracts it uses (`requests`, `publishes`, `reads`, `writes`,
  `requires`), in the order of the code, and from a contract the code that offers a
  contract with the same contract id, or one that a `matches` link joins
  with it (`exposes`, `listens`, `handles`), in any source of the map.
  From an interaction of a user interface it goes to what offers it (a
  form, a link) and then to the classes and data types it `carries`. A
  `configuration` contract ends the chain, and so does stored `data`,
  unless a `trigger` stands for data arriving there (such as files in a
  folder that one system writes and another one is started by): then the
  chain goes on to the code that handles it. Each element is followed once; a later step to it is marked
  `(shown above)`, and one behind which `--depth` leaves out steps `(goes on, not
  shown)` (`cut` in JSON). Text output indents each step by its depth.

  A JAR that several applications of the map contain is in the map once
  and uses the events and tables of each of them. `chain`, `impact` and
  `path` follow it in the application the chain is in: from an endpoint
  of one application, to that application's listeners and tables only.
  From a method of the JAR itself they show every application.

  In a view with abstractions (the default `augmented`), the chain goes
  from contract to contract instead, as the web map shows it: a method
  that offers a contract appears as its bean (with the method's name in
  parentheses), and its steps are the contracts its code uses, through
  helpers, lambdas and other beans, in the order of the code, including
  the tables it reads. Each says
  when it happens, read from the methods' control flow: `always`, the
  conditions before it (`if express()`, `if not (stock())`, `if the
  condition on line 24 holds` where the analyzer could not name it, `unless
  java.io.IOException is thrown` where a call before it in the same `try` may
  throw one that the code catches and goes on after, `if the
  call goes to OrderPort` where the call may run one of several classes; of
  more than four in one method, `…` and the innermost four), or
  `(condition unknown)`; `after …` the calls before it that reach no
  contract, without plain getters and setters; `then, after …` an earlier use it always follows;
  `while … runs` earlier uses that run in parallel and that the method has
  not waited for yet; and `(no
  provider in the map)` for a request or message that no source of the map
  serves. A listener that may not receive the message, such as one
  with a condition, has `(possible)`, and says when it runs if not just as the
  message comes: `(after commit)`, `(after rollback)`, `(after commit or at once without a
  transaction)`, `(asynchronous)`,
  `(if #order.paid)`. A step that the code starts in another thread and does not
  wait for has `(asynchronous)` too. What a pipeline of the code runs for what
  it goes through says so: `for each Order`, with `if kept` behind a filter, `may
  stop early` and `several at once`, or `if present` and `if none` for an `Optional`. What
  the framework sends once the method is over stands behind its other steps, such
  as an event that a listener returns, or under `if it fails`, such as a dead
  letter. `--view code` keeps the chain of every call, each with the conditions under which
  the code makes it (`if none`), or `again and again` for a loop. It goes through the same
  code as the other questions, also through code that the view hides (private methods, classes
  that are not public): what that does stands where the shown code runs it, with
  `(in hidden code)` (in JSON, `hidden`, and `through` with the links on the way that say when
  it runs) and without the name of the hidden method. `if hidden code gets there` says that the
  hidden code has conditions of its own. Elements of layers that the view leaves out do not
  show, nor what lies behind them.

  Before a method or a contract, the chain passes the code that
  intercepts it (filters, interceptors, aspects, framework behaviour
  such as transactions), from the outside in, as `intercepts` steps with
  their stage and phase (`(transport, before)`, `(invocation,
  after_throwing, only on failure)`); a call within one class passes no
  proxy. Code round a call that does more once it has gone on to it comes
  again behind the call, marked `(goes on)`, with the rest.
- `impact ELEMENT`: what a method or a contract sets off and what sets it
  off, as Markdown over the whole map, without the decisions and without
  a depth. Each section shows only if it has items. `element` names it
  with its stereotype (`«service» OrderService`, `«sql» inventory`: the
  technology of a contract, the kind of a part of the user interface, the
  stereotypes of a component, or the type) and its source. `triggered by` lists the entries of the map
  (those `entries` lists) from which the element can be reached, other
  than the element itself; a message channel that no code of the map
  sends to says `(no publisher in the map)`. With other maps of the user, an
  entry goes on in those that send to it (`← map orders: «kafka»
  orders.paid`), with what triggers that there indented under it and when the
  element runs, seen from there; one that no map sends to says `(no publisher
  among the maps)`. In JSON, each entry of `upstream` has these maps as
  `across`. `effects` lists the
  contracts that the element and the code it calls (also by dispatch, to
  the implementations that the web map's activity shows for the call)
  read, write, request and send to (`read «sql» customers`), and on the
  other side of a request, message or watched data that code of the map
  receives, what that code does, indented under the effect it lies
  behind: each once, in the order of the code (what a method does itself
  stands between its calls where the code makes it; a lambda counts
  where it is used), and where it is made at several places, at the one
  with the fewest requests and messages between, so that a table a
  method writes itself stands on its level even if a listener of its
  event writes it too. Where the code right behind another request,
  message or watched data makes such an effect too, a line names it there
  with `(repeated)`, without what lies behind it (`write «sql» stock
  (repeated)` under the event whose listener writes the table as well; in
  JSON, the list `repeated` next to `downstream`, each with the contract
  it is behind as `through`). Where the code makes all that stands behind
  another one, as with events whose listeners send each other, one line
  says so: `as behind «spring_event» OrderPlaced above` (in JSON, the list
  `same`, each with `through` and `as`). An effect has `(conditional)` if each way to it goes
  through a step that a method makes on some of its ways only: in a branch,
  in a loop that may run no time, after an early `return` or in a handler. Without it, the
  code makes the effect whenever it ends normally: a check that only throws is no
  condition. Where the map does not know the ways of a method, it says nothing. `path`
  names the decisions. An effect has `(possible)` instead if only a call by
  dispatch that may reach several methods (unless each of them runs: a
  listener method that several beans inherit runs once for each bean, and
  so does what it calls on `this`), a method of an object that
  the code hands to a library (`executor.execute(new Task())`), code
  that runs only where a place fails (such as the handler of an
  exception), an aspect that may not run or may not go on to the method it
  intercepts, a listener with a condition, or a `matches` link leads to it, `(after commit)` or
  `(asynchronous)` if it happens in that phase of a transaction or in another
  thread, for which nothing on the way waits: behind a listener, an `@Async` method, or a
  task that the code starts itself (it may then happen later than what follows
  it in the list; in JSON, `later`). What lies behind has this too, also in another
  map, and an entry under `triggered by` if it sets the element off only so. An
  effect that is reached at once as surely, on a way behind the same contract, has none. An
  event says `(listeners in any order)` if several run one after another and nothing
  fixes which one first (in JSON, `any_order`).
  An effect has
  `(no listener in the map)` or `(no provider in the map)` if no code of
  the map receives the message or the request. Where some of what the map
  describes could not be read, such as a damaged class file, that code may
  be there: then these texts, here and in `chain`, `diagram sequence` and the
  web map, start with `possibly` (in JSON, `"unread": true`, of `chain` at
  the step). The search visits every
  method and contract it can reach, so the lists are complete; it stops
  only after 100,000 visits, and a last item then says so. `--limit` cuts each
  section. `--details` adds the key, the id (its first 8 digits) and the
  artifact, package and class the element is in, and under each item the
  methods it comes through (`via "Orders.save"`) and its id and key
  (`id "0b84ee98", key "sql io.sdmap:order-app orders"`): in double
  quotes, so that either can be copied into another query. `notes of the
  analysis` says in one line how many places on the way the map does not know all
  of, such as a call of a library with unknown effects; `--verbose` lists them, in
  `chain` and `path` too (JSON always has each). For the decisions between a trigger and an effect, ask `path`. It
  reads the whole map in every view; the view only names the methods. A
  class or a bean stands for its methods and a data type (such as a gRPC
  message) for the operations that carry it. A package or an artifact is
  no start (`[unsupported_start]`). The effects of code that intercepts a
  method (such as an audit aspect that writes a table) are the method's
  effects too, and such code is set off by the entries of the places it
  intercepts. For a class, a data type or a table, a last section
  `shown to users` lists where its data meets a human: the interactions
  that carry it (`carried by «web» POST /owners/{}/edit, input
  firstName`) and the screens and fields that present it, with their
  screen and the fields they name (`shown by «field» Last Name (screen
  Find owners), edits lastName`). It follows `maps` from a table to its classes and
  `copies` and `derives` to the classes whose values reach them, such as
  a form object. For a table, `accesses` says what each entry does to a
  record (`create or update: «http» POST /orders/{id}`), and `values of
  status` from which value to which it takes a field that holds one of a
  list of values (`NEW → PAID: «http» POST /orders/{id}/pay`), or which it
  needs. Where more than 5 entries do the same, one line tells it, with the first 3
  below it and how many more there are; `--details` lists all. For an entry, `runs after` lists the data that it needs before it
  can get to its end, with the entries that store it and what those need in
  turn, up to 20 needs and 5 entries for each. A line says `(possible: …)`
  with the reason where it may not happen although the entry gets to its
  end, `(stays even if an error follows, …)` of a write that no
  transaction undoes, and `no save of
  this value was found` where code sets a value that nothing stores. In
  JSON: `lifecycle`.
- `path FROM TO`: what lies between two elements (as for `impact`),
  such as a trigger and an effect that `impact` lists: the effects on the
  way, the decisions that `must be` a branch for the flow to reach `TO`
  (`◇ c1`, `(every pass)` inside a loop `↻`), the exceptions that skip what
  follows (`unless … is thrown`), the target (`← target`),
  and under `side exits` the branches that leave the way. Decisions are
  numbered in the order of the output, cut to 40 characters in the tree,
  and given in full with their method and line under `conditions`.
  `--depth` (1 to 20, default 8) counts the links followed, calls
  included. If there is no path, standard output is empty and standard
  error says so (`[no_path]`), with the least `--depth` that one takes if
  only the depth is too small, and whether there is one the other way.

  The text of `impact` and `path` has ANSI colors (section headings bold
  cyan, writes red, reads blue, requests and messages magenta, decisions
  yellow, the target green, notes dim) with `--color always`, and with `--color auto` (the
  default) when standard output is a terminal, `NO_COLOR` is unset and
  `TERM` is not `dumb`. `--color never` and output to a pipe or a file
  give the same bytes as before. With the server, the client decides.
- `aspects ELEMENT`: cross-cutting behaviour, from the whole map. For a
  method or a contract (a class or a bean for its methods), what
  intercepts it, one line per place and interceptor from the outside in
  (by stage, then order): `intercepted`, the place, the code that runs,
  stage and phase, mechanism, binding, pattern and order, and `on objects
  of …` if it holds only for the objects of these classes. For code that
  intercepts (an advice method, a framework interceptor such as `aspect
  spring transaction`), where it runs, one `intercepts` line per method
  or contract. `--limit` cuts each list; a last line says how many more.
- `views`: the views of the map, the default first, one per line with its
  layers and abstractions (`none` if it has none). It takes no `--view`.
- `similar ELEMENT`: the data structures (classes, tables, messages) that
  hold the same data as `ELEMENT`. First those that facts of the map join
  to it (`maps`, `copies` and `represents` links), as `proven` with the
  link type; then the estimates of the map's inferencers (`inferences` of
  kind `similar`, see [`similarity`](../plugins/similarity/)), the highest
  value first, as `~ 0.83` with the method and the field pairs
  (`fields id=customerId, email=email`, the field of `ELEMENT` first). The
  value says how well the fields match; it is not a probability. JSON
  results have `"estimate": false` and `"proven"`, or `"estimate": true`
  with `"value"` (0 to 100), `"method"`, `"model"` and `"attributes"`. It
  looks at the whole map and takes no `--view`; a map built without
  inferencers has no estimates, and standard error says so
  (`[no_inferencers]`). The server leaves it to the client. Proven
  partners list the field pairs of their link (`maps`: field and column,
  `copies`: from and to).
- `family ELEMENT`: the families of data structures that hold `ELEMENT`
  (`inferences` of kind `family`), the highest value first. Text output
  prints each as a matrix: a line with its value and size, a line per
  structure, then a line per meaning with the field of each structure in
  the order of the structure lines (`-` where a structure has none). JSON
  results have `"value"`, `"method"`, `"model"`, `"elements"` (in the
  form of the map schema) and `"attributes"` with `"meanings"`. Like
  `similar`, it looks at the whole map and takes no `--view`.
- `complete WORD`: for the Bash completion (below), the names and keys
  of the elements in the view that start with `WORD`, ignoring case, each
  once, sorted, one per line as they are (references with control
  characters are left out). If there are more than `--limit`, a last line
  `# N results, showing M; common prefix:` gives, after a tab, the prefix
  that all of them share. JSON results have `"references"`, `"total"` and
  `"common"`.

`--view NAME` picks the view of the map a query sees, as in the web map:
the configuration's `views`, or without them `augmented` (all
abstractions: a Spring bean stands in for its class and the class's
members, a component of an OTP release for its module) and `code` (no
abstractions). Without `--view`, the first view
is used, so `augmented` for a map with abstractions. In every view, code
is shown only if other code may use it: types and members that are
`public` or `protected`, without synthetic and bridge methods, inside a
shown type. A call into a hidden function (a private method, a lambda) is
followed to the shown functions it calls, at the place in the code where
the hidden function is called, and keeps `dispatch` where the call of the
shown function has it. What the hidden function reads, writes, requests,
publishes or renders, the shown function that calls it does. With `--view` naming a view without abstractions, such as
`code`, `entries` lists the public Java API (`java` contracts) along with
the endpoints, channels and triggers. An unknown name lists the views
there are.

`ELEMENT` is an id, a unique id prefix of at least 8 digits, `TYPE:KEY`
(`unit:com.example.Foo`), `TYPE:NAME` (`channel:OrderPlaced`, where a class
and its event share the name), a key or a name. A Spring bean and its class
share their key, but each view has only one of them. A reference that
names several elements is ambiguous and the candidates are listed
(`[ambiguous_element]`, exit code 2). `--type` (repeatable) keeps
element types for `find` and `entries` and link types for `links`.
`--limit` (1 to 1000, default 50) cuts the list.

`--format text` (default) prints one line per element in aligned columns
(type, key, name, the first 12 digits of the id), for reading; scripts read
`--format json`. If the list was cut, a last line starts with `#`. Text from the map comes from the
analyzed code: control characters are written as `\u{…}` escapes and
values longer than 200 characters are cut. `--format json` prints one
canonical JSON document:

```json
{"format": "sdmap-query/2",
 "maps": [{"name": "shop", "title": "…", "sources": [{"id": "…", "snapshot": "…"}]}],
 "query": {…}, "results": [{"map": "shop", …}], "total": 120, "truncated": true}
```

Elements in it have the form of the map schema; `maps` lists the maps that
answered and, in `sources`, which snapshot each answer comes from; each
result names its map. With several maps, `total` is the sum and
`truncated` is true if any map's list was cut. The same map and arguments give the same
bytes. See [`golden/sample-app.queries.txt`](test/golden/sample-app.queries.txt)
for examples.

`diagram sequence` builds the map from the snapshot like `build`, offline,
writes no outputs, and prints the Mermaid sequence diagram of one entry point
to standard output, for example with more levels of calls than the `mermaid`
output writes:

```sh
sdmap diagram sequence "GET /owners/{id}" --depth 4 > owner.mmd
```

`ENTRY` is the name, key or id of an entry element (an HTTP endpoint, a
message channel, a scheduled job) or the key or id of a method. `--depth`
(1 to 20, default 1) is how many levels of calls it shows; a method that
receives a request or a message has a note `goes on, not shown` where its
own calls lie deeper. A request or a
published message goes to the contract and on to the methods of the map
that serve it or listen on it (asynchronous for messages), also in another
source of the map. A call that takes one of several texts, such as
`db.update(paid ? a : b)`, is an `alt one of 2 texts` with what each text
does. Cross-cutting behaviour (filters, interceptors,
transactions, aspects) stands at the calls it intercepts: code whose flow the
map knows as a message before or after the call (`«aspect» check()`) or in a frame
round it, anything else as a note (`also: Transactions`). An unknown entry lists the first ten entries of `query entries`. The
same snapshot, configuration, entry and options give the same text. Like
`query`, it looks for `ENTRY` in all maps, or those of `--map`; the one map
that has it draws the diagram, and standard error names that map.

`--view NAME` picks the view, as for `query`; without it, the first view.
In a view with abstractions (the default `augmented` of a map with Spring
beans), the diagram draws the chain of `query chain` in that view: the
beans and the channels, tables and outside services they use are the
lifelines, the uses of contracts are the messages (a request answered by
the bean that serves it, a message through its channel to each listener),
and the calls that reach no contract are notes over the bean. The uses
stand in the blocks of the code: `opt` and `alt` for its branches, `loop`
with the condition of the loop, `critical` with an `option` for each
exception that the code catches, and a note where a branch ends the method
or leaves a loop. What a method that is called again does is drawn again if
it is short, else a note says `as above`. What a method
starts in parallel stands in `par` beside what it does meanwhile, up to
where it waits. There, the diagram follows the chain to its end, or with
`--depth` only so many contracts further: a note `goes on, not shown`
stands where that cuts it. A diagram has at most 500 messages and as much text as
Mermaid draws; a note `more steps not shown` says if there are more. In a view
without abstractions (`--view code`), the diagram shows every call as
above, in the same blocks of the code, with what it reads and writes.

In a view with abstractions, the diagram goes on in the other maps of the
user, like `query chain`: a request that another map serves goes to the
bean there and returns, a message goes from its channel to the listeners
of the other maps, and what they do follows. The lifelines of each map
stand in a box `map NAME`. A request that several maps serve is an
`alt` with a branch `map NAME` for each, as only one of them answers it;
`(possible)` marks a contract that only may meet; a note `already above,
not repeated`, `cut: more maps` or `not built` a map the diagram does not
enter. A request no map serves goes to a lifeline `(no provider among the
maps)`. Each other map is drawn in its
first view. `--no-cross` stays in the map of `ENTRY`.

Messages to methods show the names and types of the parameters and the
result, such as `findById(id: long): Optional<Owner>`, where the class
files record them.

With `--structures`, the output is Markdown instead of one Mermaid
diagram: each sequence diagram under a heading, then, for each method a
message goes to whose parameters or result refer to classes of the map,
the class diagram of that data structure, each once, in the order of the
messages:

```sh
sdmap diagram sequence "GET /owners/{id}" --view code --depth 3 --structures > owner.md
```

`diagram structure` prints only the class diagram of one data structure:
of a method (a box «parameters» with its parameters and `→ result`), a
class or a data type (such as a gRPC message). Every class of the map the
structure reaches appears once, with its fields, enum constants or message
fields, and an association for each field that refers to another one,
with its role and multiplicity: `List`, `Set`, arrays and `repeated` give
`0..*`, `Map` its value type with `0..*`, `Optional` `0..1`;
`ResponseEntity`, `Mono` and `CompletableFuture` count as what they hold.
Library types stay field types. All classes are shown, up to 400 and
to what Mermaid draws (50,000 characters); a note counts the rest. `ENTRY` is the id, key or name of the method, class or data type,
or a method as `Class#method` (with or without its parameter types):

```sh
sdmap diagram structure "OwnerRepository#findById"
```

With `--similar`, `diagram structure` compares a class, a table or a
protobuf message with the structures that hold the same data, as one
Markdown table ("compare all"): a column per structure, the structure
itself first, then those that links prove (`proven: maps`), then the
estimated ones, the highest value first (`~ 0.83` in the column head); a
row per meaning, the structure's fields in their order, each partner's
paired field beside it with the pair's value, then the fields of partners
that pair with none of them. It reads the whole map with its estimates
and takes no `--view`; without inferencers, standard error says so
(`[no_inferencers]`).

```sh
sdmap diagram structure owners --similar > owners.md
```

`server` keeps your maps in memory, all of them or those of `--map NAME`
(repeatable), one server for you, so that `query` and `diagram` answer in
milliseconds, from any directory and for any maps they ask, instead of
reading the map cache for each call (on a map of 253,539 elements: 7 to 60 ms for most
questions, against about 13 s without the server). It reads the query
index that `build` wrote into memory, which takes about as long as
reading its files once (and as much memory as they take on disk), and
then reads only the rows a question needs. It loads the maps one after
the other. Without a usable query index, it reads the map
cache instead and computes an index of the whole map and one per view in
memory, once per load; `status` lists each map, its state and where it
came from:

```sh
sdmap server start      # loads the maps from the cache, waits until they are ready
sdmap query find Owner      # answered by the server
sdmap server status     # state, memory, requests and the maps; exit code 3 if it does not run
sdmap server stop       # also: restart
```

```text
state     ready
memory    118 MB (limit none)
uptime    42 s
requests  7 (last 3 s ago)
listening 127.0.0.1:34653, pid 23550
maps
  NAME     STATE      ELEMENTS  LINKS  STALE  LOADED
  greeter  ready      116       84     no     32 ms from the query index
  later    not built  -         -      -      -
  shop     ready      120       110    no     152 ms from the query index
```

While it runs, `query` (but for `query similar` and `query family`) and `diagram`
go to the server; the answers are the same bytes as without it. Without a
server, or with `--verbose` for a diagram, the command runs as before.
`--config FILE` has a server of its own for the map of that file:
`sdmap server start --config FILE` starts it, and commands with the same
`--config` go to it. The server reads the map only from the cache.
If it finds the query index damaged while answering, the command answers
without it and warns. When the configuration or the snapshot changes, it keeps answering from
the loaded map and marks each answer stale (a `[stale_map]` warning, and
`"stale": true` in JSON) until `build` or `run` has cached the new map.
It then lets go of the loaded map and loads the new one, so that only one is
in memory; the next question waits for it. A new name alone, or a source
acquired again without changes, is taken over at once.

The server listens on `127.0.0.1` only, on a random port, and accepts only
requests with the token from `server.state` (readable only by its owner);
it logs to `server.log` (see [Projects and their folders](#projects-and-their-folders)). It runs
until it is stopped; `--idle-timeout MIN` stops it after that many minutes
without a request. With `--max-memory MB`, it does not start if the maps
take more than `MB` megabytes, and says what each took
(`[max_memory]`); a map that grows past the limit later, by a new build,
is let go and answered from disk, with a warning on `build`, `run` and
each answer from it. After `sdmap build` or `sdmap run` of a map, the
server loads that map again (also one it did not have yet, after `sdmap
add`); `sdmap clean` takes the map out of it. After an update of SDMap, the next
`sdmap build` or `sdmap run` stops it and starts one of the new version with
the same options, one after the other, so that only one of them has maps in memory.
Commands in between run without a server or wait until the new one has loaded
the maps. If no new one can be started, a warning says so
(`[outdated_server]`). A server also stops, within a minute, when its
`server.state` is gone or of another server. The shell function `sdmap` (`shell/sdmap.sh`)
talks to the server itself, without starting a container or a BEAM, and
starts it as a detached container (`sdmap-server`) on the host's network,
which sees only the folders of SDMap (as a process with
`SDMAP_ENGINE=native`); after a build in a container, it tells the server
itself.

`diagnose map` measures how smoothly the UML view of the built web map runs.
It starts a headless Chromium, Chrome or Edge, opens the `webmap` output of
the configuration offline, and drives it along random but repeatable paths:
zoom with the mouse wheel, pinch, pan, jump to search entries, switch views
and Fit. Then it prints, per path, how often the view was redrawn, how many
animation frames were slower than 20 ms (one frame missed at 60 Hz, a
noticeable stutter), 34, 50 and 100 ms, and the ten slowest with the step and
what was drawn:

```text
sdmap diagnose map: HeadlessChrome/131.0.6778.85, CPU slowdown 4, 60 steps per seed
map: 6900 search entries, 2 views
frame times depend on the machine: compare runs on the same machine, not absolute values

seed 7: 4210 frames, 389 redraws, slower than 20 ms: 31, 34 ms: 12, 50 ms: 5, 100 ms: 0, slowest 83 ms, page errors: 0
      83 ms  wheel in   zoom   3.1 doublings over Fit, boxes 113, edges 0, diagrams 13, loading 6
      …
```

The output holds only numbers and step names: nothing of the map's content,
no paths and no messages from the page, so it can be passed on from a
confidential project. Nothing goes over the network and nothing is written
but a temporary browser profile, which is removed afterwards.

- Each `--seed` (1 to 4294967295) is one path; the same seed walks the same
  path. Default: 7, 21 and 42.
- `--steps` per path, 1 to 1000, default 60.
- `--slowdown` slows the browser's CPU down, 1 (not at all) to 20, default 4,
  so that stutters show on fast machines too.
- `--output` picks the web map by its `path` in the configuration, if there
  are several.
- `--browser` is the browser's executable. Without it, `SDMAP_BROWSER`, else
  the first of `chromium`, `chromium-browser`, `google-chrome`,
  `google-chrome-stable`, `chrome`, `microsoft-edge` and `msedge` on the
  `PATH`, else Chromium, Chrome or Edge in `/Applications` on macOS. In the
  container image, build it with `--build-arg BROWSER=chromium`.

It needs a POSIX shell (Linux or macOS). The browser keeps its sandbox,
except as root or inside a container, where Chromium cannot start with it.
If it exits at once with the sandbox (some hosts restrict the user
namespaces it needs), it is started again without it, and the first line of
the report says `(without sandbox)`.
Frame times depend on the machine and the browser draws without a GPU in a
container, so compare runs on the same machine rather than absolute values.
A path that fails (for example a timeout) is reported and the exit code is 1.

`update` does nothing in the CLI: it prints a hint and exits with code 2.
The Bash function `sdmap` in [`shell/sdmap.sh`](shell/sdmap.sh), which runs the
container image or the release, as `sdmap init` or `SDMAP_ENGINE` chose, handles
`sdmap update` itself (see [Installation](../docs/installation.md#shell-function)).

Bash completion for these commands is in
[`shell/sdmap-completion.sh`](shell/sdmap-completion.sh); `shell/sdmap.sh` loads it.
After `--view` it offers the names of the views: `build` and `run` keep
them in `views.txt` in the cache, so a Tab does not start `sdmap`. Before the
first build, or if the configuration names another `cache` folder, the
completion asks `sdmap query views`.

After `query show`, `links`, `chain`, `impact`, `similar`, `family` and
`path` (both elements), and after `diagram sequence` and `structure`, a Tab
completes the element from the map: the names and keys of the elements in
the view that start with what you typed, ignoring case, as `sdmap query
complete WORD` gives them. With one match it inserts it, quoted for the
shell (`new\ CleanupJob\(\)`, or inside the quote you opened); with more
than 50 it completes only as far as they all agree. While the server
runs, the completion asks it directly and answers at once.
Without it, `sdmap` answers from the cache, which takes a while (the
function of `shell/sdmap.sh` starts a container for each Tab); a hint once
per shell says to start the server.

| Exit code | Meaning |
|---|---|
| 0 | Done; warnings may have been printed |
| 1 | Done, but with errors (a source could not be read, an analyzer or output failed); everything else was processed |
| 2 | Nothing was done: wrong usage, invalid configuration, or no snapshot yet |

Problems go to standard error, one per line, with a stable code in brackets
and where they happened, for example:

```text
error: the JAR does not match the pinned revision (it is sha256:…) [revision_mismatch] (path=app.jar, source=app)
```

## Bundled plugins

| Kind | Type | Package |
|---|---|---|
| Connector | `jar` | [`sdmap_jar`](../plugins/jar/) |
| Analyzer | `jar` | [`sdmap_jar`](../plugins/jar/) |
| Analyzer | `spring` | [`sdmap_spring`](../plugins/spring/) |
| Analyzer | `flyway` | [`sdmap_flyway`](../plugins/flyway/) |
| Analyzer | `jpa` | [`sdmap_jpa`](../plugins/jpa/) |
| Analyzer | `reactor` | [`sdmap_reactor`](../plugins/reactor/) |
| Analyzer | `grpc_java` | [`sdmap_grpc_java`](../plugins/grpc_java/) |
| Analyzer | `grpc_spring` | [`sdmap_grpc_spring`](../plugins/grpc_spring/) |
| Analyzer | `lognet_grpc` | [`sdmap_lognet_grpc`](../plugins/lognet_grpc/) |
| Connector | `otp_release` | [`sdmap_beam_analyzer`](../plugins/beam/) |
| Analyzer | `beam` | [`sdmap_beam_analyzer`](../plugins/beam/) |
| Connector | `source_code` | [`sdmap_source_code`](../plugins/sourcecode/) |
| Connector | `maven` | [`sdmap_maven_analyzer`](../plugins/maven/) |
| Connector | `npm` | [`sdmap_npm`](../plugins/npm/) |
| Analyzer | `maven` | [`sdmap_maven_analyzer`](../plugins/maven/) |
| Analyzer | `npm` | [`sdmap_npm`](../plugins/npm/) |
| Connector | `sdmap` | [`sdmap`](../plugins/map_references/) |
| Analyzer | `sdmap` | [`sdmap`](../plugins/map_references/) |
| Inferencer | `similarity` | [`sdmap_similarity`](../plugins/similarity/) |
| Output | `webmap` | [`sdmap_webmap`](../plugins/webmap/) |
| Output | `mermaid` | [`sdmap_mermaid`](../plugins/mermaid/) |
| Output | `json` | [`sdmap_json`](../plugins/json/) |

## License

[AGPL-3.0-only](LICENSES/AGPL-3.0-only.txt). A commercial license is available
from the copyright holder.
