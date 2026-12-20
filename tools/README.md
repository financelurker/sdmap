<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Repository tools (`sdmap_tools`)

Checks that keep the repository's license and dependency boundaries intact.
CI runs them on every pull request. This project is not published.

Run them from this folder; the optional argument is the repository root and
defaults to `..`.

| Task | Checks |
|---|---|
| `mix sdmap.check.spdx` | Every source file carries the SPDX license identifier of its folder, in a header or in an annotation of `REUSE.toml`. Vendored files may use any license on the allowlist. |
| `mix sdmap.check.deps` | Projects depend on siblings only in the allowed direction, and never through Git or undeclared paths. |
| `mix sdmap.check.licenses` | Every fetched dependency comes from Hex under an allowed license, every package in a `package-lock.json` (JavaScript test tools) comes from the npm registry under an allowed license, and every vendored file declares an allowed license. Run `mix deps.get` in each project first. |

The folder-to-license mapping, the allowed dependency directions and the
license allowlist live in `SdmapTools.Layout`.
