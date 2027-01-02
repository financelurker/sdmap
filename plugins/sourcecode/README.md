<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Source code plugin (`sdmap_source_code`)

Delivers the source files of a project next to what was built from them. A
compiler leaves out the names of parameters, types and descriptions; the
analyzer of the built artifact takes them from here. The files are parsed
and never run.

| Plugin | Type | Does |
|---|---|---|
| `SdmapSourceCode.Connector` | connector `source_code` | Delivers the source files of a project folder or of a package of Hex |

## Configuration

Name the project folder, relative to the configuration file, beside the
source with what was built:

```json
{
  "sources": [
    {"id": "shop", "type": "otp_release", "mode": "refreshed", "options": {"path": "_build/prod/rel/shop"}},
    {"id": "code", "type": "source_code", "mode": "refreshed", "options": {"path": "."}}
  ]
}
```

`sdmap add` notes both for a project with a release in `_build`.

The source code must be that from which the release was built. Where the two
differ, the build warns. Mode `pinned` checks that the source code is still
the same.

Modules of a dependency get their names, types and descriptions, too, if its
folder is a source of its own, such as `"path": "deps/phoenix"`. A package
of Hex works as well, such as `"path": "phoenix-1.8.0.tar"`; it is read in
memory, and links and paths that lead outside are left out with a warning.

## What it delivers

| Extension | Language | Read by |
|---|---|---|
| `.ex` | Elixir | [`beam`](../beam/) |
| `.erl` | Erlang | [`beam`](../beam/) |

It also delivers the files that describe the project and its libraries:
`mix.exs`, `mix.lock`, `rebar.config`, `rebar.lock`, `hex_metadata.config`
and `*.app.src`. They name versions, packages and licenses.

Files of any other kind, such as scripts and configuration, are not
delivered, since no analyzer reads their source code. The folders `_build`, `deps` and
`node_modules` and hidden ones are left out at any depth, except for the
files that describe each library in `deps` and `_build/<profile>/lib`.

No symbolic link is followed, so that nothing outside the folder is read.
At most 10,000 files of at most 4 MiB each are read; what is left out is the
warning `large_file` or `file_limit`. The files that describe the project
count first.

## License

[AGPL-3.0-only](LICENSES/AGPL-3.0-only.txt)
