<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Agent notes: BEAM I/O plugin (`sdmap_beam_io`)

Finds the files and folders that Elixir and Erlang code reads and writes,
as `dataset` contracts of the technology
[`file`](../../spec/docs/technologies/file.md), and the environment
variables it reads, as `config_source` contracts of the technology
[`env`](../../spec/docs/technologies/env.md), and the commands of a
command line that a public `main/1` tells apart, as `operation` contracts
of the technology [`cli`](../../spec/docs/technologies/cli.md) with their
options as [`argument`](../../spec/docs/technologies/argument.md)
contracts. It builds on the `beam`
analyzer and reads the BEAM files again through
[`sdmap_beam`](../../libs/beam/), with the texts of their data flow, which
never go into the map. Nothing is loaded or executed, and no atom is
created from the files.

Details are in the [README](README.md), the rules for the whole repository
in the [root `AGENTS.md`](../../AGENTS.md).

- License: AGPL-3.0-only. Every source file carries the matching SPDX
  header.
- May depend on `spec`, `sdk` and libraries, never another plugin, declared
  with `sdmap_dep/2` in `mix.exs`. The tests read the `beam` analyzer's
  golden file and the sample release of `plugins/beam` instead.
- Environment variables: only names, never values.
- A user-visible change adds an entry under `## [Unreleased]` in
  `CHANGELOG.md`.
- Golden files are checked by the tests; after an intended change, update
  them with `SDMAP_UPDATE_GOLDEN=1 mix test` and review their diff.

## Checking a change

```sh
mix format && mix compile --warnings-as-errors && mix credo --strict
mix dialyzer && mix test --warnings-as-errors
```

Projects that use this one can break too. List and check them all from
`tools/`:

```sh
mix sdmap.affected --run
```
