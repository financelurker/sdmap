<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Agent notes: Web map output (`sdmap_webmap`)

Output `webmap`: renders the map as a static web page that works offline,
opened straight from disk. No server and no network access are needed.

Details are in the [README](README.md), the rules for the whole repository
in the [root `AGENTS.md`](../../AGENTS.md).

- License: AGPL-3.0-only. Every source file carries the matching SPDX
  header. The files in `priv/app/`, which the output copies into every web
  map, carry `AGPL-3.0-only WITH AdditionRef-SDMap-output-exception`
  instead, so that an output belongs to whoever generated it; a new file
  copied into outputs needs the same, and `SdmapTools.Layout` must list it.
- May depend on `spec`, `sdk` and libraries, never another plugin, declared
  with `sdmap_dep/2` in `mix.exs`.
- A user-visible change adds an entry under `## [Unreleased]` in
  `CHANGELOG.md`.
- The browser tests in `test/browser/` use Playwright (a test tool only,
  never part of SDMap). See the Tests section of the README for running
  them; CI runs them in Chromium and Firefox.
- Layout goldens of the browser tests live in `test/browser/golden/`; update
  them with `SDMAP_UPDATE_GOLDEN=1` as the README describes.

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
