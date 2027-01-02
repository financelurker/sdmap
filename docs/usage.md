<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Usage

This page shows how to configure a project and what SDMap writes. Every
command and option is in the [CLI reference](../cli/README.md#commands); the
full configuration format is in the
[specification](../spec/docs/configuration.md).

## Configure a project

Build your project first, then make its folder a project of SDMap:

```sh
cd ~/src/my-app
sdmap add
```

`sdmap add` looks at what the folder holds: a Maven project (`pom.xml`),
an Angular or Nx workspace (`angular.json`, `nx.json`), or a release built with `mix release` or `rebar3 release`
(`_build/<environment>/rel/<name>`), with its source code. It names the project after it
(`--name` picks another name) and writes its configuration to
`~/.config/sdmap/projects/<name>.json`, with a web map as output:

```json
{
  "config_version": "0.1.0",
  "name": "my-app",
  "sources": [
    {"id": "maven", "type": "maven", "mode": "refreshed", "options": {"path": "."}}
  ],
  "outputs": [{"type": "webmap"}],
  "services": {"grpc": ["my-app"], "http": ["my-app"]}
}
```

`services` names under which the other applications of your system reach
this one, so that flows go on from their maps into this one (see
[Flows across maps](#flows-across-maps)); change it if they call it by
another host name.

Name the sources yourself with `--source TYPE:PATH`, such as
`sdmap add --source jar:target/my-app.jar`. Paths in the configuration are
relative to the project folder; edit it to add outputs, analyzers or views.
If the folder already holds an `sdmap.json`, `sdmap add` takes it over.

SDMap keeps the snapshot, the cache and the outputs in your folders, not in
the project; on Linux, the web map is in
`~/.local/share/sdmap/<name>/webmap/index.html`. The
[CLI reference](../cli/README.md#projects-and-their-folders) lists them, for
macOS too. An output or snapshot with a `path` stays in the project folder,
such as a `frozen` snapshot that you keep with the release.

SDMap reads configurations only from these folders and no longer looks for
`sdmap.json` by itself. A configuration given with `--config FILE`, for
example in a pipeline, takes the place of the project: its paths, and
everything SDMap writes, are relative to its own folder.

### A Maven project

`sdmap add` finds a project that Maven builds and names its folder instead
of single JARs. Build it first (`mvn package`); SDMap reads the POMs and the
artifacts in the build folders and never runs Maven:

```json
{"id": "shop", "type": "maven", "mode": "refreshed", "options": {"path": "."}}
```

Each module becomes a source of its own in the map, such as
`shop/shop-core`. A module that is not built is shown without its code,
with a warning. The map also shows what each module depends on, directly or through
others, and the licenses of these libraries; for that, SDMap reads POMs
from your local Maven repository
(`~/.m2/repository`), without the network. The map names the Maven profiles of each module and those
that are active by default; add `"profiles": ["prod"]` to the options if
you built the project with `-P prod`. See the
[plugin's README](../plugins/maven/README.md) for the details.

### An Angular project or another npm workspace

`sdmap add` finds an Angular or Nx workspace. SDMap reads its sources; you
need neither build it nor install its packages, and SDMap never runs npm:

```json
{"id": "shop", "type": "npm", "mode": "refreshed", "options": {"path": "."}}
```

Each application and library becomes a source of its own, such as
`shop/web`, with the packages it needs in the versions of the lock file of
npm, yarn or pnpm. Any other project with a `package.json` is added with
`sdmap add --source npm:.`. Add `"configuration": "staging"` to the options
for a build other than the default one. See the [plugin's README](../plugins/npm/README.md) for the details.

The map has the TypeScript and JavaScript that the application starts with and
what that imports: folders, files, classes, interfaces, functions, and what uses
what. Tests and other files that nothing imports are left out; the artifact says
so. Calls and what Angular does with the code are not in the map yet. See the
[README of the analyzer](../plugins/js/README.md#the-code-of-a-project).

### An Elixir or Erlang project

`sdmap add` notes the release and, as a second source, the source code it was
built from:

```json
{"id": "otp_release", "type": "otp_release", "mode": "refreshed", "options": {"path": "_build/prod/rel/my_app"}},
{"id": "source_code", "type": "source_code", "mode": "refreshed", "options": {"path": "."}}
```

The release says what runs. The source code adds what the compiler leaves
out: names of parameters, types and descriptions, so that the map shows
`place(order: Order.t(), opts)` instead of `place/2`. `mix.exs`, `rebar.config`
and the lock file add where each library comes from, its license and what
only development needs. SDMap never runs any of it.
Build the release from the source code as it is: where the two differ, the
run warns and names how many functions do. See the
[plugin's README](../plugins/sourcecode/README.md) for the details.

## Run

Each project of SDMap is a map with the name that `sdmap add` gave it. From
any folder:

```sh
sdmap ls                 # lists the maps: name, folder, last build, web map
sdmap acquire my-app     # copies the JAR into the snapshot
sdmap build my-app       # writes the web map
sdmap open my-app        # opens the web map in the browser
```

or acquire and build in one go with `sdmap run my-app`. Name several maps,
or pass `--all` for all of them; without names, these commands do nothing,
even in the project folder.

| Command | What it does |
|---|---|
| `sdmap add` | Makes a folder a project of SDMap ([above](#configure-a-project)) |
| `sdmap ls` | Lists the maps (`--format json` for scripts) |
| `sdmap acquire MAP...` | Reads the configured sources into the snapshot |
| `sdmap build MAP...` | Builds the map and its outputs from the snapshot, offline |
| `sdmap run MAP...` | `acquire`, then `build` |
| `sdmap open MAP` | Opens the web map in the browser (`--print` prints its path) |
| `sdmap query` | Answers questions about the built maps, from any directory ([below](#query-the-map)) |
| `sdmap server` | Keeps the maps in memory, so that queries answer at once ([below](#query-the-map)) |
| `sdmap clean MAP...` | Removes the outputs, the cache and the snapshot ([below](#clean-up)) |

## Outputs

Each entry in `outputs` writes one output, from the whole map.

| Type | What it writes | Plugin |
|---|---|---|
| `webmap` | An offline web map of nested UML diagrams: `<path>/index.html` | [`webmap`](../plugins/webmap/) |
| `mermaid` | The UML diagrams as [Mermaid](https://mermaid.js.org) text: `<path>/README.md` with every diagram, and one `.mmd` file per diagram in `<path>/diagrams/`; for user interfaces also their flow, screens and interactions | [`mermaid`](../plugins/mermaid/) |
| `json` | The map as one JSON document in the form of the [map schema](../spec/priv/schemas/map.schema.json): `<path>/map.json` | [`json`](../plugins/json/) |

For example, to keep the UML diagrams next to the code, where GitHub and
GitLab draw them, add:

```json
{"type": "mermaid", "path": "docs/uml"}
```

To give other tools the whole map:

```json
{"type": "json"}
```

An output without a `path` goes to your data folder, such as
`~/.local/share/sdmap/<name>/json`; with a `path`, to that folder of the
project. A project can have one output of each type without a `path`.

## Analyzers

Analyzers start on their own when they apply: `jar` for a JAR source, then
`spring` if the JAR contains Spring, `flyway` if it bundles Flyway, `jpa` if it has JPA entities,
`html` if it has HTML documents or templates (of any source, such as the `priv/` folder of an OTP application), `ui` after it if there are interactions (where they lead),
`java_io` if its code reads or writes files through `java.io` or `java.nio.file` or reads resources in the classpath,
`java_jdbc` if its code executes statements of `java.sql` (the tables they read and write),
`java_http` if it sends requests with the JDK's own HTTP clients (the operations that it asks for),
`java_kafka` if it uses Kafka's own clients (the topics that it sends to and listens on),
`java_external` after them if it calls libraries whose effects are not known, such as a cloud storage (it names those calls),
`java_queue` after them too if its threads hand objects to each other over queues of `java.util.concurrent`, or over sinks of Reactor (who puts in and who takes out),
`java_cli` if it is a command line program written with picocli or Spring Shell (its commands and their options),
`neo4j` if it uses the Neo4j Java driver or Neo4j-OGM,
`reactor` if it uses Reactor's `Mono` or `Flux`,
`grpc_java` if it uses grpc-java, `grpc_spring` if it uses grpc-spring
(`net.devh`), `lognet_grpc` if it uses LogNet's starter, `grpc_fallback`
after them if code calls gRPC stubs whose channel none of them resolves
(it links those calls to the gRPC method in an unknown namespace, which may
reach any service of the map that serves it), and so on. `beam` applies to
an OTP release, read by the connector `otp_release` from the folder that
`mix release` or `rebar3 release` builds (`"options": {"path":
"_build/prod/rel/my_app"}`) or in
[other forms](../plugins/beam/README.md#other-forms-than-a-release-folder), such as
an escript: its applications, their dependencies, modules
and functions with their calls, and as components the modules with the
behaviour of an OTP process (such as `GenServer`) or one the release
defines; `beam_io` after it if that code reads or writes files through
`File` or `file`, reads environment variables through `System.get_env`
or `os:getenv`, or has a public `main/1`, whose commands of the command
line and their options it finds. The map lists every analyzer
with its version and whether it ran. To keep one from running, or to give it
options, add it to `analyzers`:

```json
"analyzers": [{"type": "spring", "enabled": false}]
```

Dialects are hooks inside the analyzer of their language, such as a
template dialect inside `html`. They run where they apply; `dialects`
gives them options or excludes one, as `analyzers` does:

```json
"dialects": [{"type": "thymeleaf", "enabled": false}]
```

The built-in dialect `thymeleaf` (see [`plugins/thymeleaf`](../plugins/thymeleaf/))
reads link expressions, bindings, fragments, conditions and message keys
of Thymeleaf templates. Where the message bundle is not Spring Boot's
default `messages` and the application is no Spring application, name it:

```json
"dialects": [{"type": "thymeleaf", "options": {"messages": ["messages/messages"]}}]
```

In a Spring application, the built-in dialect `thymeleaf_spring` (see
[`plugins/thymeleaf_spring`](../plugins/thymeleaf_spring/)) joins the
templates with the controllers: a form without action sends to the URL
of its page, a form's object and fields lead to the model's classes, and
message texts come from `spring.messages.basename`. With the `ui`
analyzer, a form's interaction then ends with `ok` or `error` on the
screen that the controller shows next.

The built-in dialect `htmx` (see [`plugins/htmx`](../plugins/htmx/))
reads `hx-get`, `hx-post`, `hx-put`, `hx-patch` and `hx-delete`, also
with the prefix `data-hx-`, as requests of the element, with the event
that triggers them and the `hx-target` and `hx-swap` they update.

The analyzer `js` (see [`plugins/js`](../plugins/js/)) runs after `html`
and reads the JavaScript in event handlers such as `onclick`: a call of a
function of the page, such as `confirmDelete(1)`, becomes an interaction
`script confirmDelete`, and `location.href = '/owners/find'` a request.
It parses the code and never runs it; it does not read the bodies of the
functions or `<script>` elements, which stay diagnostics
`script_not_analyzed`.

## Estimates

Inferencers estimate, after the analyzers, what the sources do not say for
certain. They run only if `inferencers` lists them. `similarity` finds data
structures that hold the same data: Java data classes, database tables, the
nodes and relationships of a graph database and
protobuf messages, also across technologies, by the names and types of
their fields:

```json
"inferencers": [{"type": "similarity"}]
```

Its estimates go into the map apart from the facts, as `inferences`. Each
has a value from 0 to 100, shown as `~ 0.83`: how well the fields of the
two structures match, not a probability. Pairs that facts already join
(such as a JPA entity and its table) get no estimate. The web map lists
both in the panel of a class, a table or a message; so does
`sdmap query similar`:

```sh
sdmap query similar org.example.Customer
sdmap query family org.example.Customer
sdmap diagram structure org.example.Customer --similar > customer.md
```

`query family` shows the groups of structures that hold the same data,
with a matrix of their fields; `diagram structure --similar` puts a
structure and its partners side by side as a Markdown table.

Both also look into the user's other maps: a class that a call, an
endpoint or a message carries holds the same data as the class that the
contract it meets in another map carries in the same role, such as the
body that a client sends and the body that the provider takes. These
partners say their map and the contracts (`across … via «http» POST
/payments/{id}`), and are `possible` where the contracts only may meet;
their fields pair by name. Estimates and families compare the
structures of one map. `--no-cross` stays in the map.

`match` rates how likely two contracts whose address patterns overlap
(a `matches` link, such as a folder that one system writes and another
one watches) meet at run time, from 0 to 100 by fixed rules:

```json
"inferencers": [{"type": "match"}]
```

See [`plugins/similarity`](../plugins/similarity/).

## Bundled modules

If your product bundles modules that are SDMap projects of their own, name
their `map.json` as sources of type `sdmap`: the bundled libraries then
refer to the modules' maps, or contain their elements. See
[`plugins/map_references`](../plugins/map_references/). A module's `json`
output without a `path` is in its data folder, such as
`~/.local/share/sdmap/<module>/json`; name that folder, or give the output a
`path` in the module's folder and name that one. `sdmap add` notes a source
of type `sdmap` that reads from an `sdmap/` folder, the place of outputs
before.

To follow an entry of the product into its modules, down to the tables
and services they use, list the module JARs as `jar` sources of one map
instead, or name the Maven project: calls and injections then lead from
one module to the other.

## Cache

The build keeps what it found in a cache, in `~/.cache/sdmap/<name>` (for
a configuration given with `--config`, in `sdmap/cache` next to it; set
another folder with `"cache"`). As long as the snapshot, the configuration
and SDMap stay the same, the next `sdmap build` or `sdmap run` skips the analysis
of the JARs and only renders the outputs; the result is the same.
After a change, the web map is made again only where the change affects it: the cache
also holds the parts of the last one and what each was made from. Of several
applications in one map, only those whose JAR has changed (with the JARs that only
they bundle) are analyzed again class by class; the cache holds what the others gave.
The same holds for what Spring does in them, unless the map also has a JAR that is
neither a complete application nor in one of them: it may run with each of them.
To analyze again in any case, such as to measure the time, remove the folder of the cache.

The cache holds the whole map, unfiltered, so treat it like the snapshot: it
ignores itself in Git (through its own `.gitignore`) and must not be
published.

## Query the map

`sdmap query` answers small questions about the built maps from the cache, for
example for coding agents. It asks all maps, or only those named with
`--map`, wherever it runs:

```sh
sdmap query entries
sdmap query entries --map shop
sdmap query entries --technology java
sdmap query find Owner
sdmap query links "GET /owners/{id}" --direction in --depth 2
sdmap query similar Owner
sdmap query impact "POST /orders"
sdmap query path "POST /orders" orders.placed
sdmap query aspects unit:org.example.OrderService
```

`entries` lists what the map exposes: HTTP endpoints, channels, jobs. The
public API of code, in Java the public and protected methods of public
classes and on the BEAM the exported functions of an application, is
listed only for a map that exposes none of these, as a library, or when
asked for with `--technology java` or `--technology beam`; `--exported`
keeps the Java packages that the module descriptor exports.

`impact` shows, for a method or a contract (or a class, bean or message
type, for its methods or the operations that carry it), the entries from which it can
be reached (`triggered by`) and what it sets off (`effects`): the tables
it reads and writes, the requests it makes and the messages it sends,
also in the code it calls and on the other side of a request or message
that the map's code receives, indented under the request or message they
lie behind. Both cover the whole map, without the decisions, so they are
complete and quick. An effect that only some ways through the code make, such as one in a
branch or after an early `return`, says `(conditional)`; `path` then names the decisions. For a class, a data type or a table, `impact` adds
where its data meets a human (`shown to users`): the interactions of the
user interface that carry it and the screens and fields that present it.
For a table it also says which entry creates, updates, deletes or reads its
records (`accesses`) and from which value to which it takes a field such as
a status (`values of status`), and for an entry what it `runs after`: the
data that has to be there first, and the entries that store it. An access without
`(possible …)` surely happens when the entry gets to its end without an error.
The answer is Markdown, with technologies as stereotypes (`«sql»`), and
shows only the sections that have items; `--details` adds to each item
the methods it comes through, its id and its key, in double quotes, to
copy into other queries. `notes of the analysis` says how much the map
does not know there, such as calls of libraries whose effects are not known;
`--verbose` lists it:

```text
## element

- «method» OrderService.place
- source: app

## triggered by

- «kafka» cart.checked-out (no publisher in the map)
- «http» POST /orders

## effects

- read «sql» customers
- publish «kafka» orders.rejected (conditional, no listener in the map)
- request «http» POST /payments (conditional, no provider in the map)
- write «sql» orders (conditional)
- publish «kafka» orders.placed (conditional)
  - write «sql» shipments (conditional, asynchronous)
```
 `chain` from such an
interaction goes on to the classes it carries.
Where the analysis could not tell what the code does, such as the name of a
file that only the running program knows, `impact` and `path` count that
under `notes of the analysis`, and `chain` at its end. With `--verbose` they name each
method. `query show` lists the notes of an element, and diagrams and the web map show
them where they draw it. Something may be missing there:

```text
## notes of the analysis

- ProductFileManagerImpl.addProductImage: lines 195, 220: the path of a file access has no constant part, so the file is not known
```

If an artifact could not be read, or a class file in it, the map may miss more than
that: who hears an event, or what implements an interface. Every answer and every
diagram then says `possibly no listener in the map` instead of `no listener in the map`,
and so for a provider, a publisher, an implementation and an entry. A call of an
interface that one class implements is then `possible` where the class that could not be
read may implement it too: where the head of its file is whole, this holds for its own
interfaces and its super class only, else for every interface. Not marked is that such a
class without a whole head may also override a method of an ordinary class. `query show`
names the reason at the artifact (`unread`), and `sdmap run` warns about each file.

`path FROM TO` then shows what lies between two elements, such as a
trigger and an effect from `impact`: the effects on the way, the decisions
that must hold, and the branches that leave the way. On a terminal, both
are colored. Neither changes the map or the cache: they read the calls and
the control flow that the map already holds.

Cross-cutting behaviour, such as a servlet filter, a transaction or an
aspect, runs where a method is called without a call in the code.
`chain`, `impact` and `path` pass it as the specification's chain rule
says: before a method or a contract, the code that intercepts it runs,
from the outside in (by stage, then order). Where nothing tells the order of
several, they say so (`order not known among 2`), as they do of the handlers of
an error, of which one runs (`one of 3`). What an aspect does after it
goes on to the method (`proceed()`) comes behind what the method does. A
call within one class does not pass a proxy. A call that leaves the application, such as a gRPC
request, passes the client interceptors of the client it goes through
(a gRPC channel, the Spring `RestTemplate`, `RestClient` or
`WebClient` bean whose field the code calls it on, or an OpenFeign
client with its `RequestInterceptor` beans, or the Kafka template with
its producer interceptors), then what intercepts its contract on the way
out; a Kafka or RabbitMQ listener passes what its listener container
factory registers; sequence diagrams and the web map's activities show them at it.
`aspects ELEMENT` lists what intercepts a method,
contract or class, with stage, phase and pattern (for an aspect at a step
within the method, such as a call or a field, with its line), and, for an advice
method or a framework interceptor, where it runs. The validation of an object
behind `@Valid` is one interceptor, such as `Validation of Order`; its checks and
those of the objects in it follow. For an entity class it
lists first its callbacks, such as JPA's `@PrePersist` methods and entity
listeners (also the default listeners and callbacks of `orm.xml`), with
the events they run at. Where code saves, removes or
finds an entity through its life (a Spring Data repository, an
`EntityManager`), `chain`, `impact` and `path` run those callbacks too,
so that what a listener writes counts as an effect; a bulk update or
JDBC runs none. Saving or removing an entity also does so to the
entities its associations cascade to (`cascade = ALL`, `orphanRemoval`):
saving an Order writes its lines' table and runs their callbacks, `possible`
since an order may have no lines;
loading reads the tables of the associations loaded with the entity
(`EAGER`, the default of `@ManyToOne` and `@OneToOne`), `possible` after a query,
which may find nothing. Other associations read their tables at the call that
first needs what they hold, such as `order.getLines().size()`, also `possible`:
they may be there already. The join and collection tables of its to-many
fields (`@ManyToMany`, `@ElementCollection`) are written with it.
Spring Data JDBC reads and writes the tables of a whole aggregate. Hibernate Envers writes the audit table of the entity
that changes (`orders_AUD`) and `REVINFO`; saving an Order does not
reach the audit tables of other entities. Sequence diagrams and the activities and sequences of
the web map have the callbacks as steps before and after such a call, each with
its events: `on persist`.

A map may hold several applications that contain the same JAR. The JAR's
code is in the map once and uses the events and tables of each
application. `chain`, `impact` and `path` follow it in the application
the chain is in: from an endpoint of one application they show that
application's listeners and tables, not those of the others. From a
method of the JAR itself they show every application. A filter or an advice that not
each of them has only may run (`possible`) for the endpoints of the JAR.

Each call reads the map from the cache, which takes seconds for a large
map. For many questions in a row, start the server once, from any folder:
it keeps all your maps (or those of `--map`) in memory, loads a map again
after `sdmap run` and lets go of it after `sdmap clean`. While it runs,
`sdmap query` and `sdmap diagram` answer in milliseconds, with the same
output:

```sh
sdmap server start
sdmap query find Owner
sdmap server stop
```

The Bash completion completes elements too: `sdmap query impact OwnerSe`
and a Tab gives `OwnerService`, or lists the names that start with it. It
answers at once while the server runs, and slowly without it.

See the [CLI reference](../cli/README.md#commands).
[`agents/`](../agents/) has an Agent Skill and an `AGENTS.md` section that
teach coding agents to use it (Apache-2.0, so you can copy them into any
repository).

## Flows across maps

When each application of a system is a map of its own, `query chain`,
`impact` and `path` follow a flow from one map into the next: from a
request to the map that serves it, from a message to the maps that listen
to it.

```text
$ sdmap query impact "POST /orders/{id}/pay" --map orders
## element

- «http» POST /orders/{id}/pay
- map: orders
- source: app

## effects

- request «http» POST /payments/{id}
  → map payments: «http» POST /payments/{id}
    - request «http» GET /items/{id}
      → map shipping: «http» GET /items/{id} (possible)
        - request «http» GET /orders/{id}/state (no provider among the maps)
- publish «kafka» orders.paid
  → map shipping: «kafka» orders.paid (possible)
    - request «http» GET /orders/{id}/state (no provider among the maps)
```

`impact` also follows it backward: what sets an element off may lie in the map that
sends to it.

```text
$ sdmap query impact orders.paid --map shipping
...
## triggered by

- ← map orders: «kafka» orders.paid (possible)
  - «http» POST /orders/{id}/pay
```

`diagram sequence` draws the same flow, with the lifelines of each map in
a box named after it, and the maps that may answer one request in
the branches of an `alt`:

```mermaid
sequenceDiagram
  actor p0 as Caller
  box map orders
  participant p1 as Api
  participant p6 as orders.paid (kafka)
  end
  box map payments
  participant p2 as Api
  end
  box map shipping
  participant p3 as Api
  participant p7 as Listener
  end
  box map warehouse
  participant p5 as Api
  end
  participant p4 as orders (no provider among the maps)
  p0->>p1: POST /orders/{id}/pay
  p1->>p2: POST /payments/{id}
  alt map shipping
    p2->>p3: GET /items/{id} (possible)
    p3->>p4: GET /orders/{id}/state
    p3-->>p2:
  else map warehouse
    p2->>p5: GET /items/{id} (possible)
    Note over p5: Work.run(id: Long)
    p5-->>p2:
  end
  p2-->>p1:
  p1-)p6: publish
  p6-)p7: message (possible)
  p7->>p4: GET /orders/{id}/state
```

A request meets an operation of another map for certain when it names
the service (the host of its URL) under which that map is reached: the
name the application gives itself, or one of the map's `services`. Without
a name on one side, they meet only possibly. `--no-cross` stays in one
map. The [CLI reference](../cli/README.md#commands) has the details.

`path` finds a way that leaves a map and comes back into it, too, such
as a request that another map serves and that publishes a message the
first map listens to. Where several maps have the start or the target,
`--from-map` and `--to-map` say which:

```sh
sdmap query path "POST /orders/{id}/pay" shipping.done --from-map orders --to-map orders
```

`show` and `links` name, of a contract, where it meets contracts of the
other maps: where a request or message goes on, and where an operation or
channel is reached from.

```text
$ sdmap query show "POST /payments/{id}" --map payments
...
links in   exposes 1
across in  ← map orders: «http» POST /payments/{id} 4635a19c1a1b
```

The web maps of your maps are linked the same way: zooming into a call
that leaves a map opens the activity that serves it in the other map's
web map, as deep as you zoom, and the page's title names the way, such as
`orders › pay() › payments › Api.pay(…)`. The panel of a contract lists
where it goes on in other maps and where it comes from, each with a link
into that map's web map. Keep the web maps where `sdmap`
writes them, beside each other: each page loads the others from there.

The Mermaid diagrams of your maps are linked too: beside the Mermaid
folder of each map, `mermaid.across.md` (named after the folder) lists
for each sequence diagram whose flow leaves the map the contracts it
leaves through, with links to the diagrams of the other maps that it goes
on in.

## Clean up

`sdmap clean MAP` removes the outputs, the cache and the snapshot, from your
folders and from the project folder, so that both are as before the first
run. It removes only what SDMap wrote,
never your sources.
