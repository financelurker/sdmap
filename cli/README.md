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
                                          (build and run: [--no-cache])
sdm clean   [--config FILE]               remove the outputs, the map cache and
                                          the snapshot
sdm query find TERM [--type T]... [--limit N]
                                          elements whose name or key contains TERM
sdm query show ELEMENT                    one element: attributes, parents, links
sdm query links ELEMENT [--direction in|out|both] [--type LINK]... [--depth N] [--limit N]
                                          elements linked to ELEMENT
sdm query entries [--type T]... [--limit N]
                                          endpoints, jobs, channels, remote endpoints
                 query options: [--format text|json] [--max-visibility LEVEL] [--config FILE]
sdm diagram sequence ENTRY [--depth N] [--max-visibility LEVEL] [--config FILE] [--verbose] [--no-cache]
                                          print the Mermaid sequence diagram of an
                                          entry point (endpoint, job) or a method
sdm diagnose map [--config FILE] [--output PATH] [--seed N]... [--steps N]
                 [--slowdown N] [--browser PATH]
                                          measure how smoothly the UML view of the
                                          web map runs (needs Chromium, Chrome or
                                          Edge); prints only numbers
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

`build`, `run` and `diagram sequence` keep what the analyzers found in the
map cache (`cache` in the configuration, default `sdm/cache`) and reuse it
while the snapshot, the configuration and SDM itself are unchanged: then
the JARs are not analyzed again, and the result is the same. A refreshed
acquire of an unchanged JAR keeps the cache valid, because only the
retrieval time changes. `--no-cache` analyzes in any case and replaces the
cached map. With `--verbose`, the log says whether the cache was used and
how long each analyzer took. A cache file that cannot be used is reported
as warning `[invalid_cache]` and the JARs are analyzed again.

`clean` removes what SDM wrote: every output directory that carries SDM's
marker file `.sdm-output` (one without it is reported as `[not_removed]`
and kept, exit code 1), the cache's own files, and the snapshot's manifest
and blobs, including those of `frozen` sources, which the next acquire then
reads anew. Folders that become empty are
removed up to the folder of the configuration; the sources themselves are
never touched. It prints what it removed.

`query` answers small questions about the built map, for people and for
coding agents that should not read a whole map. It reads the map **only
from the map cache** and never analyzes: if `build` or `run` has not built
the current snapshot yet, it fails at once with `[no_map]` (exit code 2).

- `find TERM`: elements whose key or name contains `TERM`, ignoring case;
  exact matches first, then those that start with it, then the rest.
- `show ELEMENT`: one element with its attributes, its parents and the
  number of its links by type.
- `links ELEMENT`: the elements reached over links, breadth first, up to
  `--depth` steps (1 to 5, default 1); `--direction out` (default) follows
  links from the element, `in` links to it, `both` either way.
- `entries`: the HTTP endpoints, scheduled jobs and message channels the
  system offers and the remote endpoints it requests, each with the methods
  that realize it.

`ELEMENT` is an id, a unique id prefix of at least 8 digits, `TYPE:KEY`
(`class:com.example.Foo`), a key or a name. A Spring bean and its class
share their key; such a reference is ambiguous and the candidates are
listed (`[ambiguous_element]`, exit code 2). `--type` (repeatable) keeps
element types for `find` and `entries` and link types for `links`.
`--limit` (1 to 1000, default 50) cuts the list. `--max-visibility` works
as for `diagram sequence`: by default only the least restrictive level.

`--format text` (default) prints one line per element with tab-separated
columns (type, key, name, the first 12 digits of the id) and, if the list
was cut, a last line starting with `#`. Text from the map comes from the
analyzed code: control characters are written as `\u{…}` escapes and
values longer than 200 characters are cut. `--format json` prints one
canonical JSON document:

```json
{"format": "sdm-query/1", "map": "…", "sources": [{"id": "…", "snapshot": "…"}],
 "query": {…}, "results": […], "total": 120, "truncated": true}
```

Elements in it have the form of the map schema; `sources` says which
snapshot the answer comes from. The same map and arguments give the same
bytes. See [`golden/sample-app.queries.txt`](test/golden/sample-app.queries.txt)
for examples.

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

`diagnose map` measures how smoothly the UML view of the built web map runs.
It starts a headless Chromium, Chrome or Edge, opens the `webmap` output of
the configuration offline, and drives it along random but repeatable paths:
zoom with the mouse wheel, pinch, pan, jump to search entries, switch views
and Fit. Then it prints, per path, how often the view was redrawn, how many
animation frames were slower than 20 ms (one frame missed at 60 Hz, a
noticeable stutter), 34, 50 and 100 ms, and the ten slowest with the step and
what was drawn:

```text
sdm diagnose map: HeadlessChrome/131.0.6778.85, CPU slowdown 4, 60 steps per seed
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
- `--browser` is the browser's executable. Without it, `SDM_BROWSER`, else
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
