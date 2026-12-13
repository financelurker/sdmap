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

**Status:** early development. Nothing is usable yet. The first milestone is a
thin vertical slice: Git history and code of one repository, through the core
data model, to Markdown output, driven by a command line tool.

## Repository layout

This repository holds several Mix projects. Each has its own `mix.exs`,
lockfile, license and changelog, and is released on its own.

| Folder | Package | Contents | License |
|---|---|---|---|
| [`spec/`](spec/) | `sdm_spec` | Open specification: data model, snapshot and configuration ([docs](spec/docs/README.md)) | Apache-2.0 (schemas, code), CC-BY-4.0 (text) |
| [`sdk/`](sdk/) | `sdm_sdk` | Plugin SDK and behaviours | Apache-2.0 |
| [`core/`](core/) | `sdm_core` | Builds the map from a snapshot | AGPL-3.0-only |
| [`cli/`](cli/) | `sdm_cli` | Command line interface | AGPL-3.0-only |
| `plugins/` | | Built-in connectors, analyzers and outputs (from the first plugin on) | AGPL-3.0-only |
| [`tools/`](tools/) | not published | Repository checks used by CI | AGPL-3.0-only |

Dependencies point one way: `spec <- sdk <- core <- cli`, and plugins depend
only on `spec` and `sdk`. The CLI also depends on the built-in plugins, which
it bundles. CI enforces this, the license of every file, and the licenses of
all dependencies and vendored files.

## Development

Install the versions in [`.tool-versions`](.tool-versions) (for example with
`asdf` or `mise`), then work inside a project folder:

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
