<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Agent notes: Repository tools (`sdmap_tools`)

Checks that keep the repository's license and dependency boundaries intact.
CI runs them on every pull request. This project is not published.

Details are in the [README](README.md), the rules for the whole repository
in the [root `AGENTS.md`](../AGENTS.md).

- License: AGPL-3.0-only. Every source file carries the matching SPDX
  header.
- Depends on no other project of the repository.
- Not published, so there is no changelog.
- `mix sdmap.affected` lives here; `SdmapTools.Layout` holds the folder
  licenses, dependency directions and license allowlist.

## Checking a change

```sh
mix format && mix compile --warnings-as-errors && mix credo --strict
mix dialyzer && mix test --warnings-as-errors
```
