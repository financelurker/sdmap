<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Changelog

All notable changes to `sdmap_js_analyzer` are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Changed

- A URL to `localhost` or a loopback address names no service any more: its `namespace`
  stays empty.
- The analyzer reads the files that embedded code names through their
  source and knows no packaging: it no longer requires `jar` and reads
  JARs no more itself, so the handlers in the HTML files of other
  sources, such as an Erlang/OTP release, are read too. A file it cannot
  read is a `skipped_entry` located by its source and path.

### Removed

- The options `max_entries`, `max_entry_size`, `max_total_size` and
  `max_ratio`: a JAR is read within the limits of its connector.

### Added

- Analyzer `js_code`: the folders, files, classes, interfaces, enums, types and functions of the
  TypeScript and JavaScript of an npm project, what uses what, and which packages each
  application imports. Only what the application gets to from its start is in the map.
- `js_code` says which constructs of the code the map leaves out so far, how often each occurs and
  where first. `priv/catalog/typescript.tsv` has every construct of TypeScript, JavaScript, Angular and
  RxJS, and what the map does with it.
- The analyzer reports its progress over the sources through `progress`
  in its input, and over the scripts of each through `nested`, for the
  progress bars of `sdmap run`; its result does not depend on it.

- Analyzer `js`: reads the code of HTML event handlers (`on…`
  attributes and `javascript:` URLs) that `html` marks, parses it with
  `SdmapJs` and never runs it. A call of a function of the page becomes the
  interaction `script <name>` the element offers, unless it goes with the
  element's own link or submit; a navigation to a constant path becomes
  a `GET` request the element offers. Scripts and handlers it cannot read
  are `script_not_analyzed` diagnostics.
- A function that a script of the page itself declares is offered as
  `script <name> in <file>`, with the file that declares it, so that
  functions of the same name on different pages are not one interaction.

### Changed

- Renamed the Mix application `sdm_js_analyzer` to `sdmap_js_analyzer` and its modules from
  `SdmJsAnalyzer` to `SdmapJsAnalyzer`.
