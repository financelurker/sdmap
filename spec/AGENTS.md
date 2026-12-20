<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: CC-BY-4.0
-->

# Agent notes: SDMap specification (`sdmap_spec`)

The open, versioned specification of the Software Documentation Map: the map
data model and the map-to-map reference format, with machine-readable
schemas.

Details are in the [README](README.md), the rules for the whole repository
in the [root `AGENTS.md`](../AGENTS.md).

- License: Apache-2.0 for schemas and code, CC-BY-4.0 for Markdown text.
  Every source file carries the matching SPDX header.
- Depends on no other project of the repository.
- A user-visible change adds an entry under `## [Unreleased]` in
  `CHANGELOG.md`.
- A change to the data model updates the schema, the spec text, the version,
  the changelog and the tests together. A breaking change needs a major
  version and a migration path; ask before making one.
- Every project but `tools` depends on the spec, so a change here affects
  them all.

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
