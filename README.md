<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Software Documentation Map

Software Documentation Map (SDM) generates documentation of a software system
from many sources: code and Git history, issues and pull requests, existing
docs, tests and CI, and shippable artifacts. The result is a **map**: a graph
of a release's elements and their links (requirement to code, code to test,
ticket to release, source to artifact, dependencies, CVE findings, docs, and
links to other maps), rendered into the outputs each project chooses.

The build is offline and deterministic: the same snapshot, configuration and
SDM version always produce byte-identical output.

**Status:** early development. The first technical slice works end to end: a
built Java JAR is analyzed statically and rendered as an offline web map of
nested UML diagrams: you zoom from the component diagram of the artifact over
its package diagram down to the classes of each package and their members,
with layers you can show and hide. A tile view of the same map stays
available.

## Getting started

Build the `sdm` command (needs the Erlang/OTP and Elixir versions in
[`.tool-versions`](.tool-versions)) from a full clone of this repository. The
CLI uses its sibling folders (`core/`, `libs/`, `plugins/…`) as path dependencies, so
building the `cli/` folder on its own fails with "the dependency is not
available".

```sh
git clone https://github.com/financelurker/software-documentation-map.git
cd software-documentation-map/cli
mix local.hex --force   # once per machine; Mix needs Hex to fetch dependencies
MIX_ENV=prod mix deps.get
MIX_ENV=prod mix escript.build   # writes ./sdm
```

Both Mix commands need `MIX_ENV=prod`. If a wrapper or container runs `mix`,
it must see the whole repository and pass `MIX_ENV` through.

Or build a container image instead, with Docker or Podman and no local
Erlang or Elixir. Alpine is the default base; Debian is available too:

```sh
docker build -t sdm .                                  # Alpine
docker build -t sdm:debian --build-arg BASE=debian .   # Debian
```

Add `--build-arg BROWSER=chromium` to put Chromium into the image, for
`sdm diagnose map` (it makes the image a few hundred MB larger). With the
shell function below: `sdm update --build-arg BROWSER=chromium`.

In the root folder of the project you want to map, write `sdm.json`. Paths
in it are relative to that folder, so `target/my-app.jar` below is the JAR
your build produced:

```json
{
  "config_version": "0.1.0",
  "name": "My app",
  "snapshot": "sdm/snapshot",
  "visibility": {"levels": ["public", "internal", "confidential"], "default": "confidential"},
  "sources": [
    {"id": "app", "type": "jar", "mode": "refreshed", "visibility": "internal",
     "options": {"path": "target/my-app.jar"}}
  ],
  "outputs": [{"type": "webmap", "path": "sdm/map", "max_visibility": "internal"}]
}
```

Then run, from the same folder:

```sh
sdm acquire   # copies the JAR into the snapshot
sdm build     # writes sdm/map/index.html; open it in a browser
```

or both in one go with `sdm run`.

The build keeps what it found in a cache, `sdm/cache` (set another folder
with `"cache"` in `sdm.json`). As long as the snapshot, the configuration
and SDM stay the same, the next `sdm build` or `sdm run` skips the analysis
of the JARs and only renders the outputs; the result is the same.
`--no-cache` analyzes again in any case. The cache holds the whole map,
unfiltered, so treat it like the snapshot: it ignores itself in Git
(through its own `.gitignore`) and must not be published.

`sdm query` answers small questions about the built map from the cache,
for example for coding agents: `sdm query entries`, `sdm query find
Owner`, `sdm query links "GET /owners/{id}" --direction in --depth 2`. See
the [CLI](cli/README.md#commands).
[`agents/`](agents/) has an Agent Skill and an `AGENTS.md` section that
teach coding agents to use it (Apache-2.0, so you can copy them into any
repository).

`sdm clean` removes the outputs, the cache and the snapshot, so that the
project folder is as before the first run. It removes only what SDM wrote,
never your sources.

To get the UML diagrams as [Mermaid](https://mermaid.js.org) text as well,
for example to keep them next to the code, where GitHub and GitLab draw
them, add a second output:

```json
{"type": "mermaid", "path": "docs/uml", "max_visibility": "public"}
```

It writes `docs/uml/README.md` with every diagram and one `.mmd` file per
diagram in `docs/uml/diagrams/`.

To get the map itself as one JSON document, in the form of the
[map schema](spec/priv/schemas/map.schema.json), for other tools:

```json
{"type": "json", "path": "sdm/json", "max_visibility": "internal"}
```

It writes `sdm/json/map.json`.

Analyzers start on their own when they apply: `jar` for a JAR source,
then `spring` if the JAR contains Spring, and so on. The map lists every
analyzer with its version and whether it ran. To keep one from running,
or to give it options, add it to `analyzers`:

```json
"analyzers": [{"type": "spring", "enabled": false}]
```

If your product bundles modules that are SDM projects of their own, name
their `map.json` as sources of type `sdm_map`: the bundled libraries then
refer to the modules' maps, or contain their elements. See [`plugins/sdm_map`](plugins/sdm_map/).

With the container image, mount the folder that holds `sdm.json` at `/work`:

```sh
docker run --rm -v "$PWD":/work sdm run   # acquire, then build
```

With Docker, add `--user "$(id -u):$(id -g)"` so that the files belong to
you; rootless Podman does that already. On hosts with SELinux enforcing (for
example Fedora or RHEL), the container cannot read a mounted folder until it
is relabeled: append `:Z` to the volume, as in `-v "$PWD":/work:Z` (this
applies to every mount below as well). Both images build byte-identical maps,
which CI checks.

To type `sdm` instead, source [`cli/shell/sdm.sh`](cli/shell/sdm.sh) from
Bash. Link it rather than copy it, so that every new shell loads the version
of your checkout:

```sh
mkdir -p ~/.bashrc.d   # then, in this repository:
ln -s "$PWD/cli/shell/sdm.sh" ~/.bashrc.d/sdm.sh
```

Fedora and RHEL read `~/.bashrc.d` by default. Elsewhere, add this to
`~/.bashrc`:

```sh
for f in ~/.bashrc.d/*.sh; do [ -r "$f" ] && . "$f"; done
```

It defines the function `sdm` and loads the Bash completion of `sdm` from
[`cli/shell/sdm-completion.sh`](cli/shell/sdm-completion.sh) (commands,
options, and `.json` files after `--config`):

- `sdm ...` runs the image with the nearest folder, from the current one
  upwards, that holds `sdm.json` mounted at `/work`. It adds `:Z` when
  SELinux is enabled and, with Docker, `--user`.
- `sdm update` runs in the shell, not in the container: it pulls this
  repository (fast-forward only), rebuilds the image and reloads the function
  and the completion in the current shell, so new commands are ready right
  away. It prints one line per step and shows the output of git and the
  build only for a step that fails; `-v` or `--verbose` shows all of it. Its
  own options come first: the first other argument and all after it go to
  the build command, and `--` ends its own options
  (`sdm update -v -- --no-cache`). The CLI's own `update` command does
  nothing but print a hint.

`SDM_ENGINE` (`podman` or `docker`; default: Podman if installed) and
`SDM_IMAGE` (default: `sdm`) change the engine and image, for example
`SDM_IMAGE=sdm:debian sdm update --build-arg BASE=debian`.

If you installed the escript instead, link only the completion:
`ln -s "$PWD/cli/shell/sdm-completion.sh" ~/.bashrc.d/sdm-completion.sh`.

See the [CLI](cli/README.md) and the [specification](spec/docs/README.md)
for details.

## Repository layout

This repository holds several Mix projects. Each has its own `mix.exs`,
lockfile, license and changelog, and is released on its own.

| Folder | Package | Contents | License |
|---|---|---|---|
| [`spec/`](spec/) | `sdm_spec` | Open specification: data model, snapshot and configuration ([docs](spec/docs/README.md)) | Apache-2.0 (schemas, code), CC-BY-4.0 (text) |
| [`sdk/`](sdk/) | `sdm_sdk` | Plugin SDK and behaviours | Apache-2.0 |
| [`core/`](core/) | `sdm_core` | Builds the map from a snapshot | AGPL-3.0-only |
| [`cli/`](cli/) | `sdm_cli` | Command line interface | AGPL-3.0-only |
| [`libs/java_archive/`](libs/java_archive/) | `sdm_java_archive` | Readers for JARs and class files, shared by plugins | AGPL-3.0-only |
| [`libs/uml/`](libs/uml/) | `sdm_uml` | UML diagrams of a map and their Mermaid text, shared by outputs | AGPL-3.0-only |
| [`plugins/jar/`](plugins/jar/) | `sdm_jar` | Connector and analyzer for Java JARs | AGPL-3.0-only |
| [`plugins/spring/`](plugins/spring/) | `sdm_spring` | Analyzer for Spring (Boot) applications | AGPL-3.0-only |
| [`plugins/webmap/`](plugins/webmap/) | `sdm_webmap` | Offline web map output | AGPL-3.0-only (bundles Leaflet, BSD-2-Clause) |
| [`plugins/mermaid/`](plugins/mermaid/) | `sdm_mermaid` | UML diagrams as Mermaid text and Markdown | AGPL-3.0-only |
| [`plugins/json/`](plugins/json/) | `sdm_json` | The map as one JSON document | AGPL-3.0-only |
| [`plugins/sdm_map/`](plugins/sdm_map/) | `sdm_map` | References to the maps of bundled modules | AGPL-3.0-only |
| [`agents/`](agents/) | not published | Agent Skill and `AGENTS.md` section for coding agents | Apache-2.0 |
| [`tools/`](tools/) | not published | Repository checks used by CI | AGPL-3.0-only |

Dependencies point one way: `spec <- sdk <- core <- cli`. Libraries in
`libs/` hold code that several plugins share and depend only on
`spec` and `sdk`. Plugins depend on `spec`, `sdk` and libraries, never on
each other or on the core. The CLI also depends on the built-in plugins,
which it bundles. CI enforces this, the license of every file, and the licenses of
all dependencies and vendored files.

## Development

Install the versions in [`.tool-versions`](.tool-versions) (for example with
`asdf` or `mise`), or use the build stage of the [`Dockerfile`](Dockerfile),
which has them (`docker build --target build -t sdm-dev .`, then mount the
whole repository, for example
`docker run --rm -it -v "$PWD":/src -w /src/core sdm-dev mix test`). Work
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
mix sdm.check.spdx && mix sdm.check.deps && mix sdm.check.licenses
```

Sibling projects are path dependencies during development. Publishing a
package to Hex requires `SDM_HEX=1`, which resolves siblings from Hex instead.

## Licensing

SDM is dual licensed. The core, the command line interface, the built-in
plugins and later the server and web app are available under the
[GNU Affero General Public License v3.0 only](LICENSES/AGPL-3.0-only.txt) and
under a commercial license from the copyright holder. The plugin SDK is
licensed under [Apache-2.0](LICENSES/Apache-2.0.txt). The specification is
licensed under Apache-2.0 for schemas and reference code and
[CC-BY-4.0](LICENSES/CC-BY-4.0.txt) for its text.

Every source file states its license in an SPDX header. Files that cannot
carry one, such as JSON, and vendored third-party files, which keep their own
license, are listed in [`REUSE.toml`](REUSE.toml).

"Software Documentation Map" is a name owned by the project owner.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md).
