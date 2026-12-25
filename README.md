<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Software Documentation Map

Software Documentation Map (SDMap) is meant to generate documentation of a
software system from many sources: code and Git history, issues and pull
requests, existing docs, tests and CI, and shippable artifacts. The result is
a **map**: a graph of a release's elements and their links (requirement to
code, code to test, ticket to release, source to artifact, dependencies, CVE
findings, docs, and links to other maps), rendered into the outputs each
project chooses.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/sdmap-overview-dark.dc8e1d55.png">
  <img src="docs/images/sdmap-overview-light.f2e2fc65.png" alt="Overview: SDMap builds a map of a release from code, artifacts, requirements, tickets and runtime data. Agents use it to understand impact before they change code, people use it to see what agents build, and pipelines use it to check releases.">
</picture>

> **Early development.** Most of the above is the goal, not the current
> state. SDMap has no release yet, and the configuration format, the map
> schema and the CLI still change without notice. Try it, but do not build
> on it yet.

## What works today

The first slice works end to end, for one kind of artifact:

- **Sources:** built Java archives (JAR, WAR, EAR), analyzed statically
  from their bytecode, and the maps of bundled modules that are SDMap projects
  of their own. Nothing else is read yet: no source code, Git history,
  tickets, tests or existing docs.
- **Analysis:** packages, classes, members and their dependencies; for
  Spring (Boot) applications also beans, HTTP endpoints, configuration keys
  and database tables.
- **Outputs:** an offline web map of nested UML diagrams that you zoom from
  the artifact down to class members; the same diagrams as Mermaid text; the
  map as one JSON document.
- **Queries:** `sdmap query` answers questions about the built map, for
  example for coding agents ([`agents/`](agents/) has an Agent Skill).
- **Principles in place:** the build is offline and deterministic (same
  inputs, byte-identical output).
- **Delivery:** a CLI, as a container image (Alpine or Debian) or a Mix
  release that runs without a container.

Not there yet, among others: other languages and artifact types, Git and
ticket sources, requirements, tests, third-party licenses, CVE findings,
secret detection, a static website or Markdown documentation output, a CI
step, and the server with a web app.

## One change, three views

A developer asks a coding agent to let customers cancel orders in a small
order service. This is how the agent, the reviewer and the CI pipeline see
that change in the same map. The service is the
[`order-app`](plugins/jar/test/fixtures/order-app/) test fixture, the change
is [`order-app-cancel`](plugins/jar/test/fixtures/order-app-cancel/); every
output below is real SDMap output.

### The agent knows the effects before it writes code

Which endpoints and topics does the service have, including the services
it calls?

```console
$ sdmap query entries | cut -f2
kafka - cart.checked-out
kafka - orders.placed
kafka - orders.rejected
http orders POST /orders
http payments POST /payments
```

What does placing an order set off, across tables, topics and other
services?

```console
$ sdmap query impact 'POST /orders'
## element

- «http» POST /orders
- source: order

## effects

- write «sql» audit_log
- read «sql» customers
- publish «kafka» orders.rejected (no listener in the map)
- read «sql» inventory
- write «sql» inventory
- request «http» POST /payments (no provider in the map)
- write «sql» orders
- publish «kafka» orders.placed
  - write «sql» shipments
```

So a cancellation has more to undo than the row in `orders`: the reserved
`inventory`, the payment and the shipment. The agent reads this from the
map in a few hundred bytes instead of opening every class on the way.

### The reviewer sees what was built

The web map of the change, from the whole service down to the new method.
The service now has two HTTP entries and three emitted events:

![The order service as a component, with its HTTP API, events, database and configuration](docs/images/example-map-overview.c989537f.png)

Zoomed into `OrderController`: `cancel` writes `audit_log` and `orders` and
publishes `orders.cancelled`, but touches neither `inventory` nor
`payments`. The gap is visible without reading the diff.

![OrderController with place and cancel, their triggers and their effects](docs/images/example-map-detail.fb8ec4cf.png)

### The pipeline checks every change

A CI step compares the entry points of the change with an approved list and
fails on anything new:

```console
$ sdmap run
$ sdmap query entries --format json | jq -r '.results[].element.name' > entries.txt
$ diff approved-entries.txt entries.txt
1a2
> orders.cancelled
4a6
> POST /orders/{id}/cancel
$ echo $?
1
```

For the details, the same step prints the impact of each new entry point:

```console
$ sdmap query impact 'POST /orders/{id}/cancel'
## element

- «http» POST /orders/{id}/cancel
- source: order

## effects

- write «sql» audit_log
- write «sql» orders
- publish «kafka» orders.cancelled (no listener in the map)
```

Nobody listens to `orders.cancelled` yet: a finding for the review, before
the change ships.

## Quick start

Build the container image (needs Docker or Podman):

```sh
git clone https://github.com/financelurker/sdmap.git
cd sdmap
docker build -t sdmap .
```

In the root folder of the project you want to map, write `sdmap.json`, with
the path of the JAR your build produced:

```json
{
  "config_version": "0.1.0",
  "name": "My app",
  "snapshot": "sdmap/snapshot",
  "sources": [
    {"id": "app", "type": "jar", "mode": "refreshed", "options": {"path": "target/my-app.jar"}}
  ],
  "outputs": [{"type": "webmap", "path": "sdmap/map"}]
}
```

Then run SDMap from that folder and open `sdmap/map/index.html` in a browser:

```sh
docker run --rm -v "$PWD":/work sdmap run
```

On Fedora or RHEL, use `-v "$PWD":/work:Z`. To type just `sdmap`, or to use
the release without a container, see [Installation](docs/installation.md).

## Documentation

| Topic | Where |
|---|---|
| Container image, shell function, release | [Installation](docs/installation.md) |
| Configuration, outputs, analyzers, cache, queries | [Usage](docs/usage.md) |
| Every command and option, exit codes | [CLI reference](cli/README.md) |
| Data model, configuration format, map references | [Specification](spec/docs/README.md) |
| What each plugin reads or writes | READMEs in [`plugins/`](plugins/) |
| What a plugin provides so that others use its facts, such as activities | [Writing plugins](docs/plugins.md) |
| Teaching coding agents to use SDMap | [`agents/`](agents/) |

## Repository layout

This repository holds several Mix projects. Each has its own `mix.exs`,
lockfile, license and changelog, and is released on its own.

| Folder | Package | Contents | License |
|---|---|---|---|
| [`spec/`](spec/) | `sdmap_spec` | Open specification: data model, snapshot and configuration ([docs](spec/docs/README.md)) | Apache-2.0 (schemas, code), CC-BY-4.0 (text) |
| [`sdk/`](sdk/) | `sdmap_sdk` | Plugin SDK and behaviours | Apache-2.0 |
| [`core/`](core/) | `sdmap_core` | Builds the map from a snapshot | AGPL-3.0-only |
| [`cli/`](cli/) | `sdmap_cli` | Command line interface | AGPL-3.0-only |
| [`libs/java_archive/`](libs/java_archive/) | `sdmap_java_archive` | Readers for JARs and class files, shared by plugins | AGPL-3.0-only |
| [`libs/java_flow/`](libs/java_flow/) | `sdmap_java_flow` | Where a value in Java code comes from: fields, collections, lambdas and callers, shared by plugins | AGPL-3.0-only |
| [`libs/files/`](libs/files/) | `sdmap_files` | Files and classpath resources as contracts, shared by plugins | AGPL-3.0-only |
| [`libs/protobuf_wire/`](libs/protobuf_wire/) | `sdmap_protobuf_wire` | Reader of the Protocol Buffers wire format and of file descriptors, shared by plugins | AGPL-3.0-only |
| [`libs/beam/`](libs/beam/) | `sdmap_beam` | Reader of BEAM files and of Erlang terms written as text, shared by plugins | AGPL-3.0-only |
| [`libs/aspectj/`](libs/aspectj/) | `sdmap_aspectj` | Parser and matcher of AspectJ pointcut expressions, shared by plugins | AGPL-3.0-only |
| [`libs/sql/`](libs/sql/) | `sdmap_sql` | Reader of SQL schema files and migrations, shared by plugins | AGPL-3.0-only |
| [`libs/cypher/`](libs/cypher/) | `sdmap_cypher` | Reader of Cypher queries: the labels, relationship types and procedures they use | AGPL-3.0-only |
| [`libs/html/`](libs/html/) | `sdmap_html` | Tolerant HTML parser with source positions and limits, shared by plugins | AGPL-3.0-only |
| [`libs/xml/`](libs/xml/) | `sdmap_xml` | Reader of untrusted XML documents into a tree (no entities, no external DTDs, limits), shared by plugins | AGPL-3.0-only |
| [`libs/maven/`](libs/maven/) | `sdmap_maven` | Reader of Maven POMs and of the modules, parents, properties, profiles and dependencies (resolved as Maven does it) of a project (never runs Maven), shared by plugins | AGPL-3.0-only |
| [`libs/spel/`](libs/spel/) | `sdmap_spel` | Parser of the Spring Expression Language with source positions and limits (parses, never evaluates), shared by plugins | AGPL-3.0-only |
| [`libs/js/`](libs/js/) | `sdmap_js` | Parser of JavaScript expressions and statement lists, as in event handler attributes, with source positions and limits (parses, never evaluates), shared by plugins | AGPL-3.0-only |
| [`libs/spring_config/`](libs/spring_config/) | `sdmap_spring_config` | Readers of Spring configuration files and values, shared by plugins | AGPL-3.0-only |
| [`libs/reach/`](libs/reach/) | `sdmap_reach` | Where a chain goes on from a contract and the code that offers it, shared by the query and outputs | AGPL-3.0-only |
| [`libs/uml/`](libs/uml/) | `sdmap_uml` | UML diagrams of a map and their Mermaid text, shared by outputs | AGPL-3.0-only |
| [`plugins/jar/`](plugins/jar/) | `sdmap_jar` | Connector and analyzer for Java JARs | AGPL-3.0-only |
| [`plugins/spring/`](plugins/spring/) | `sdmap_spring` | Analyzer for Spring (Boot) applications | AGPL-3.0-only |
| [`plugins/flyway/`](plugins/flyway/) | `sdmap_flyway` | Analyzer for Flyway database migrations | AGPL-3.0-only |
| [`plugins/html/`](plugins/html/) | `sdmap_html_analyzer` | Analyzer for HTML documents and templates: screens, forms, links, buttons and the requests they send; hosts the dialects of HTML | AGPL-3.0-only |
| [`plugins/thymeleaf/`](plugins/thymeleaf/) | `sdmap_thymeleaf` | Dialect `thymeleaf` of the HTML analyzer: link expressions, bindings, fragments (shared areas such as a layout's navigation), conditions and message keys | AGPL-3.0-only |
| [`plugins/thymeleaf_spring/`](plugins/thymeleaf_spring/) | `sdmap_thymeleaf_spring` | Dialect `thymeleaf_spring` of the HTML analyzer: joins Thymeleaf templates with Spring MVC controllers (the page's URL, model classes and fields a form carries and shows, validation errors, message texts) | AGPL-3.0-only |
| [`plugins/htmx/`](plugins/htmx/) | `sdmap_htmx` | Dialect `htmx` of the HTML analyzer: the requests `hx-get`, `hx-post`, `hx-put`, `hx-patch` and `hx-delete` send, with their trigger, target and swap | AGPL-3.0-only |
| [`plugins/js/`](plugins/js/) | `sdmap_js_analyzer` | Analyzer for JavaScript in HTML event handlers: the functions a handler calls and the pages it navigates to (parses, never runs scripts) | AGPL-3.0-only |
| [`plugins/ui/`](plugins/ui/) | `sdmap_ui` | Analyzer for the flow of user interfaces of every technology: where interactions lead, and requests that no code serves | AGPL-3.0-only |
| [`plugins/jpa/`](plugins/jpa/) | `sdmap_jpa` | Analyzer for JPA entities and the tables they map | AGPL-3.0-only |
| [`plugins/java_io/`](plugins/java_io/) | `sdmap_java_io` | Analyzer for the files and classpath resources that Java code reads and writes (`java.io`, `java.nio.file`, `Class.getResource`) | AGPL-3.0-only |
| [`plugins/neo4j/`](plugins/neo4j/) | `sdmap_neo4j` | Analyzer for the nodes, relationships and procedures of Neo4j that Java code uses through the Neo4j Java driver and Neo4j-OGM | AGPL-3.0-only |
| [`plugins/reactor/`](plugins/reactor/) | `sdmap_reactor` | Analyzer for the chains of operators that Java code writes with Reactor's `Mono` and `Flux` | AGPL-3.0-only |
| [`plugins/grpc_java/`](plugins/grpc_java/) | `sdmap_grpc_java` | Analyzer for gRPC services and clients in Java code (grpc-java) | AGPL-3.0-only |
| [`plugins/grpc_spring/`](plugins/grpc_spring/) | `sdmap_grpc_spring` | Analyzer for gRPC services and clients of grpc-spring (`net.devh`) | AGPL-3.0-only |
| [`plugins/lognet_grpc/`](plugins/lognet_grpc/) | `sdmap_lognet_grpc` | Analyzer for gRPC services of LogNet's grpc-spring-boot-starter | AGPL-3.0-only |
| [`plugins/beam/`](plugins/beam/) | `sdmap_beam_analyzer` | Connector and analyzer for OTP releases (Elixir and Erlang) | AGPL-3.0-only |
| [`plugins/beam_io/`](plugins/beam_io/) | `sdmap_beam_io` | Analyzer for the files that Elixir and Erlang code reads and writes, the environment variables it reads, and the commands and options of its command line | AGPL-3.0-only |
| [`plugins/maven/`](plugins/maven/) | `sdmap_maven_analyzer` | Connector and analyzer for Maven projects: the built artifact of every module, its dependencies with their licenses, and the profiles | AGPL-3.0-only |
| [`plugins/webmap/`](plugins/webmap/) | `sdmap_webmap` | Offline web map output | AGPL-3.0-only |
| [`plugins/mermaid/`](plugins/mermaid/) | `sdmap_mermaid` | UML diagrams and user interfaces as Mermaid text and Markdown | AGPL-3.0-only |
| [`plugins/json/`](plugins/json/) | `sdmap_json` | The map as one JSON document | AGPL-3.0-only |
| [`plugins/similarity/`](plugins/similarity/) | `sdmap_similarity` | Inferencers that estimate which data structures hold the same data, and how likely matching contracts meet | AGPL-3.0-only |
| [`plugins/map_references/`](plugins/map_references/) | `sdmap` | References to the maps of bundled modules | AGPL-3.0-only |
| [`agents/`](agents/) | not published | Agent Skill and `AGENTS.md` section for coding agents | Apache-2.0 |
| [`tools/`](tools/) | not published | Repository checks used by CI | AGPL-3.0-only |

Dependencies point one way: `spec <- sdk <- core <- cli`. Libraries in
`libs/` hold code that several plugins share and depend only on
`spec`, `sdk` and other libraries, without cycles. Plugins depend on `spec`, `sdk` and libraries, never on
each other or on the core. The CLI also depends on the built-in plugins,
which it bundles. CI enforces this, the license of every file, and the licenses of
all dependencies and vendored files.

## Development

Install the versions in [`.tool-versions`](.tool-versions) (for example with
`asdf` or `mise`), or use the build stage of the [`Dockerfile`](Dockerfile),
which has them (`docker build --target build -t sdmap-dev .`, then mount the
whole repository, for example
`docker run --rm -it -v "$PWD":/src -w /src/core sdmap-dev mix test`). Work
inside a project folder:

```sh
cd core
mix deps.get
mix test
```

Each project runs `mix format --check-formatted`, `mix credo --strict`,
`mix dialyzer` and `mix test` in CI. The repository checks run from `tools/`:

```sh
cd tools
mix sdmap.check.spdx && mix sdmap.check.deps && mix sdmap.check.licenses
```

Sibling projects are path dependencies during development. Publishing a
package to Hex requires `SDMAP_HEX=1`, which resolves siblings from Hex instead.

## Licensing

SDMap is dual licensed. The core, the command line interface, the built-in
plugins and later the server and web app are available under the
[GNU Affero General Public License v3.0 only](LICENSES/AGPL-3.0-only.txt) and
under a commercial license from the copyright holder. The plugin SDK is
licensed under [Apache-2.0](LICENSES/Apache-2.0.txt). The specification is
licensed under Apache-2.0 for schemas and reference code and
[CC-BY-4.0](LICENSES/CC-BY-4.0.txt) for its text.

What SDMap generates belongs to you: you decide under which terms you share
or publish a map, its JSON, Markdown, Mermaid diagrams or web map. The few
files that the web map output copies from SDMap into every output (its page,
scripts and style) carry the
[SDMap Output Exception](LICENSES/AdditionRef-SDMap-output-exception.txt),
which lets you convey them as part of an output under terms of your choice.

Every source file states its license in an SPDX header. Files that cannot
carry one, such as JSON, and vendored third-party files, which keep their own
license, are listed in [`REUSE.toml`](REUSE.toml).

"Software Documentation Map" is a name owned by the project owner.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md).
