<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# BEAM plugin (`sdmap_beam_analyzer`)

Maps an OTP release, as `mix release` or `rebar3 release` builds it: its
applications, their modules, their functions and the calls between them,
read from the `.app`, `.rel` and `.beam` files through
[`sdmap_beam`](../../libs/beam/). Nothing in the release is executed or
loaded.

| Plugin | Type | Does |
|---|---|---|
| `SdmapBeamAnalyzer.Connector` | connector `otp_release` | Delivers the files of a release, or of applications in another form, that describe its applications and modules |
| `SdmapBeamAnalyzer.Analyzer` | analyzer `beam` | Builds the release's elements, the links between them and the control flow of its functions |

## What it finds

The elements follow the spec's
[attributes of BEAM elements](../../spec/docs/data-model.md#attributes-of-beam-elements):

| Element | From |
|---|---|
| `artifact` (layout `otp-release`, or one of the [other forms](#other-forms-than-a-release-folder)) | The release: name and version from `releases/<version>/<name>.rel` for the version in `releases/start_erl.data`, and its ERTS version; `cookie` if it has the file `releases/COOKIE`, which is never opened |
| `library` | Each application with an `.app` file, with its version, description, the applications it needs and which of them are optional. Applications that Erlang/OTP or Elixir ship get `otp: true` and no further elements |
| `namespace` | The module name prefixes of an application's modules |
| `unit` | Each module, with its `kind` (module, struct, exception, protocol, implementation, behaviour), behaviours and source file; a struct or exception with its `fields` in the order of `defstruct`, each public; an Erlang module with its native `records` |
| `function` | Each function and macro, exported (`access: ["public"]`) or not (`["private"]`), and the body of each anonymous function (`kind: "anonymous"`, `access: ["private", "synthetic"]` as a Java lambda body, named such as `fn 0 in run/2`), with its first line, and `generated: true` if a macro wrote it; and each callback of a behaviour (`kind: "callback"`, no code), unless the behaviour has a function of that name and arity |
| `component` (layer `otp`) | Each module with a behaviour of an OTP process or application (`gen_server`, `gen_statem`, `gen_event`, `supervisor`, `application`, and Elixir's `GenServer`, `Supervisor`, `DynamicSupervisor`, `Application`) or a behaviour that the release defines, keyed and named by the module. It `represents` the module, as a Spring bean its class, and its `stereotypes` name the behaviours: `gen_server`, `supervisor`, `application`, or for a behaviour of the release the last part of its name, such as `analyzer` for `SdmapSdk.Analyzer` |
| `data_type` (layer `json_schema`) | Each JSON schema that an application ships in `priv/` (a JSON object whose `$schema` names a draft of json-schema.org), each of its definitions in `$defs` that is an object or an enum, and each enum of their properties, under the application's library; attribute `json_schema` with the `file`, the `kind` (`object` or `enum`), the `fields` (`name`, `type`, `label`: `required`, `optional` or `repeated`, and `ref` to another data type) or the `values`. Conditions, patterns and bounds are left out |
| `resource_file` (layer `resources`) | Each file that an application ships in `priv/`, keyed by the application and the file's path in it, such as `my_app/priv/static/app.js`, under the application's library, with its `path` in the release, `size`, `sha256` and `media_type` |

The public API of each application is its contracts of the technology
[`beam`](../../spec/docs/technologies/beam.md): an `operation` under the
artifact for each exported function and macro and each callback of a
behaviour, in the namespace of the application, such as
`beam sdmap_sdk SdmapSdk.Element#new/3`, which the function `exposes`.
Functions that the compiler generates, such as `__struct__/0`, are left
out. Functions with `@doc false` count: `mix release` strips the
documentation from the modules, so they cannot be told apart.
`sdmap query entries --technology beam` lists the API.

A module that names a file of `priv/` of its application with Elixir's
`@external_resource`, as it does to embed the file when it is compiled,
`reads_resource` that file with `compile_time: true`. Only the part of the
recorded path from a folder `priv/` on is compared, so that the paths of
the machine that built the release never reach the map.

Each application gets a `depends_on` link to every application it needs
that the release holds. Each unit `references` every other unit of the
map whose module its code or its literals name, such as the module of a
struct it builds or matches, as a Java class references every class it
names. Each function `calls` the functions of the map
that its code calls by name and the anonymous functions it creates, in
the order of the code; the calls in other functions that the compiler
generates count for the function that calls them. Each exported
function `implements` the callback of the same name and arity of each
behaviour of its module that the map holds, or `overrides` the
behaviour's function of that name, as the functions of a protocol's
implementation do. Behaviours outside the map, such as `gen_server`,
get no links.

Each function with code gets the attribute `control_flow`: its control
flow read from the code, as a graph in the terms of a UML activity
(calls, anonymous functions, decisions with their conditions where they
can be named, merges, raises, `try` regions, and where the arguments of
calls come from and what returns return; see the
[data model](../../spec/docs/data-model.md#control-flow) and
`SdmapBeam.ControlFlow`). It makes the map larger; the option
`"control_flow": false` leaves it out.

A release keeps neither the names of parameters nor types and
descriptions. With its source code as a source of the type
[`source_code`](../sourcecode/), its modules, functions and callbacks get them:
`parameter_names`, `parameters`, `returns`, `documentation`, `deprecated`,
the `type` of the fields of a struct and whether they are `required`, and
the records of Erlang that are tuples. Conditions name the parameters, too,
instead of `arg1`. The source code never adds an element, a link or a step.

The files of Mix, Rebar and Hex there say which applications are the
project's own, where each library comes from (`purl`) and under which
`licenses`. Libraries that the project needs but the release does not
contain, such as those of its tests, are in the map with `bundled: false`.
The files are read as text and never run:

- A value that `mix.exs` computes, such as a version from another file, is
  not known. Libraries named in a branch count on every way.
- `rebar.config.script` is not read.
- Where a library comes from a folder outside the project (`path:`), only
  the release says that it is there.
- Licenses of libraries are known only if `deps` or `_build` holds them.

| Warning | Meaning |
|---|---|
| `other_version` | The project names another version of an application than the release has |
| `unknown_library` | The project names libraries that are neither in the release nor in a lock file |
| `unreadable_project_file` | A file of the project cannot be parsed |
| `no_source_code` | The map has no source code of the release |
| `module_not_in_source_code` | The source code has some modules of an application, but not this one |
| `source_code_moved`, `not_in_source_code`, `not_in_release` | Functions are at another line in the source code, or only one of the two has them: the source code may be that of another release |
| `unreadable_source_code`, `unreadable_declaration` | A file, or a declaration that only a macro makes valid, cannot be parsed |

A file that cannot be read, a module that two applications hold and a
module that its application does not list are reported as warnings; the
rest of the release is still mapped. A module whose code cannot be read
keeps its exported functions, without lines and calls. A call on a
module known only at run time (`module.run(x)`) leads to the callback of
that name and arity, with `dispatch` and `heuristic`, where one callback
of the map's behaviours matches, or the calling module's own one. Other
calls whose target is known only at run time and calls of Erlang/OTP and
Elixir have no link.

## Configuration

The connector reads the folder that `path` names, relative to the
configuration file:

```json
{"sources": [{"type": "otp_release", "path": "_build/prod/rel/my_app"}]}
```

It reads only `releases/start_erl.data`, `releases/*/*.rel`, the
protocols as the release runs them in `releases/*/consolidated`, the
release's configuration `releases/*/sys.config` and
`releases/*/runtime.exs` (which the `beam_io` analyzer reads),
`lib/*/ebin/*.app|*.beam` and `lib/*/priv/**` (up to 16 folders deep) of
the applications that Erlang/OTP and Elixir do not ship, never the
runtime. A symbolic link among them is an error; in `priv/`, one is
skipped, and a file larger than 64 MiB is left out with a warning. The analyzer starts
on its own for every `otp_release` source; its only option is
`control_flow` (see above).

### Other forms than a release folder

`path` may also name one of these. A file is recognized by its content:

| Form | Such as | Layout |
|---|---|---|
| A release as an archive: TAR, compressed with gzip or not, or ZIP | `_build/prod/my_app-1.0.0.tar.gz` | `otp-release` |
| An escript | `my_app` | `escript` |
| An archive of Mix or Erlang | `my_app-1.0.0.ez` | `mix-archive` |
| Compiled applications without a release, such as a library | `_build/prod`, `_build/prod/lib/my_app` or its `ebin` | `otp-applications` |

- Archives are read in memory, up to 1 GiB, and never unpacked to disk. Links
  and paths that lead outside are left out with the warning `archive_entry`.
- An escript has no files of `priv/`. In `_build`, `priv/` is mostly a link to
  the project, which is not followed: the warning `priv_link` says so.
- An `.ez` archive and a folder `ebin` hold protocols without the list of their
  implementations, so that calls of these are found less exactly than in a
  release.
- `.ez` archives within a release are not read.
- A program that Burrito or Bakeware packed is not read, nor is an escript of
  source code only. The error says which folder to name instead.
- A package of Hex holds source code: name it in a source of the type
  [`source_code`](../sourcecode/).

A schema does not say which files follow it. Which files of the release
carry a schema's data type is the option `schemas` of the analyzer
[`beam_io`](../beam_io/), which makes the files.

## Test fixture

`test/fixtures/sample-release/` holds a small release of an Elixir and an
Erlang application, built from `src/`. Rebuild or verify it with Erlang/OTP
and Elixir of `.tool-versions`:

```sh
test/fixtures/sample-release/build.sh          # rebuild
test/fixtures/sample-release/build.sh --check  # compare with a fresh build
```

After a change to the analyzer, update the golden file with
`SDMAP_UPDATE_GOLDEN=1 mix test` and review its diff.

## License

[AGPL-3.0-only](LICENSES/AGPL-3.0-only.txt)
