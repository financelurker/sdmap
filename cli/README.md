<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# SDM command line interface (`sdm_cli`)

The `sdm` command line tool.

Status: early development. Packaged as an escript, which needs Erlang/OTP
(see [`.tool-versions`](../.tool-versions)) on the machine that runs it.

## Build

Build from a full clone of the repository: `core/`, `libs/` and `plugins/…` next to
this folder are path dependencies, so `cli/` alone does not build.

```sh
cd cli
mix local.hex --force            # once per machine; Mix needs Hex
MIX_ENV=prod mix deps.get
MIX_ENV=prod mix escript.build   # writes ./sdm
```

Both Mix commands need `MIX_ENV=prod`; without it the second one checks the
`dev` environment instead.

Alternatively, build the container image from the repository root (see the
[`Dockerfile`](../Dockerfile)); Alpine is the default base, and
`--build-arg BASE=debian` selects Debian:

```sh
docker build -t sdm .
docker run --rm -v "$PWD":/work sdm build
```

On hosts with SELinux enforcing, mount the folder with `:Z`
(`-v "$PWD":/work:Z`); otherwise reading `sdm.json` fails with "permission
denied".

## Commands

```text
sdm acquire [--config FILE] [--verbose]   read the sources into the snapshot
sdm build   [--config FILE] [--verbose]   build the map and its outputs, offline
sdm run     [--config FILE] [--verbose]   acquire, then build
sdm diagram sequence ENTRY [--depth N] [--max-visibility LEVEL] [--config FILE] [--verbose]
                                          print the Mermaid sequence diagram of an
                                          entry point (endpoint, job) or a method
sdm update                                does nothing; see below
sdm version                               print the version
sdm help                                  print this help
```

The configuration defaults to `sdm.json` in the current directory; its
format is described in the specification's
[configuration.md](../spec/docs/configuration.md).

`run` does acquire and then build, as two separate steps: the build still
reads only the snapshot. If acquire does nothing (exit code 2), the build
does not run. If single sources fail, the build runs with their previous
snapshot entries and the errors are reported. `run` exits with the higher
exit code of the two steps.

`diagram sequence` builds the map from the snapshot like `build`, offline,
writes no outputs, and prints the Mermaid sequence diagram of one entry point
to standard output, for example with more levels of calls than the `mermaid`
output writes:

```sh
sdm diagram sequence "GET /owners/{id}" --depth 4 --max-visibility internal > owner.mmd
```

`ENTRY` is the name, key or id of an entry element (an HTTP endpoint, a
scheduled job) or the key or id of a method. `--depth` (1 to 20, default 1)
is how many levels of calls it shows. `--max-visibility` is the most
restrictive visibility level the diagram may contain; it defaults to the
least restrictive configured level (usually `public`), so nothing internal
is shown by accident. An unknown entry lists the entry points there are. The
same snapshot, configuration, entry and options give the same text.

`update` does nothing in the CLI: it prints a hint and exits with code 2.
The Bash function `sdm` in [`shell/sdm.sh`](shell/sdm.sh), which runs the
container image, handles `sdm update` itself (see the
[README](../README.md)); if you installed the escript, define your own alias
or function for updating.

Bash completion for these commands is in
[`shell/sdm-completion.sh`](shell/sdm-completion.sh); `shell/sdm.sh` loads it.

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
| Connector | `jar` | [`sdm_jar`](../plugins/jar/) |
| Analyzer | `jar` | [`sdm_jar`](../plugins/jar/) |
| Analyzer | `spring` | [`sdm_spring`](../plugins/spring/) |
| Connector | `sdm_map` | [`sdm_map`](../plugins/sdm_map/) |
| Analyzer | `sdm_map` | [`sdm_map`](../plugins/sdm_map/) |
| Output | `webmap` | [`sdm_webmap`](../plugins/webmap/) |
| Output | `mermaid` | [`sdm_mermaid`](../plugins/mermaid/) |
| Output | `json` | [`sdm_json`](../plugins/json/) |

## License

[AGPL-3.0-only](LICENSES/AGPL-3.0-only.txt). A commercial license is available
from the copyright holder.
