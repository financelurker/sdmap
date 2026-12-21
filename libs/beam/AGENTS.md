<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Agent notes: BEAM file reader (`sdmap_beam`)

A bounded reader of BEAM files and of Erlang terms written as text, shared
by the Software Documentation Map plugins that analyze Elixir and Erlang
code. `SdmapBeam.Module.read/1` reads what a BEAM file says about its
module; `SdmapBeam.TermText.read/1` reads `.app` and `.rel` files. The
input is untrusted: parse it, never load or evaluate it, and never create
atoms from it (no `String.to_atom/1`, `binary_to_term/1`, `beam_lib` or
`:erl_scan` on it).

Details are in the [README](README.md), the rules for the whole repository
in the [root `AGENTS.md`](../../AGENTS.md).

- License: AGPL-3.0-only. Every source file carries the matching SPDX
  header.
- May depend on `spec`, `sdk` and other libraries, without cycles, declared
  with `sdmap_dep/2` in `mix.exs`.
- A user-visible change adds an entry under `## [Unreleased]` in
  `CHANGELOG.md`.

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
