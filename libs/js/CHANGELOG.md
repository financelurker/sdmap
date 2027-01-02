<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Changelog

All notable changes to `sdmap_js` are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- `SdmapJs.Constructs`: which constructs a file holds, and how often. `SdmapJs.Scope.outside/1`:
  the names that a file uses and does not declare.
- `SdmapJs.Resolver` follows `rootDirs`, `moduleSuffixes` and `customConditions` of
  `tsconfig.json` and the `imports` of `package.json`, and knows whether an import without a use
  stays in the code that runs (`verbatimModuleSyntax`).
- `SdmapJs.Outline`: what a file declares, its classes with their members, and which names each
  of them uses. `SdmapJs.Scope`: which names code takes from around it.
- `SdmapJs.Module`: what a file imports and exports. `SdmapJs.Resolver`: which file an import
  names, as the `tsconfig.json` and the packages of the project say.
- `SdmapJs.Json`: reads JSON files with comments, such as `tsconfig.json`.
- `SdmapJs.Tree.reduce/3`: walks a tree.
- `SdmapJs.parse_program/2`: reads whole files of JavaScript and TypeScript
  with every construct of both languages, decorators and JSX included.
  `SdmapJs.Node` has `types` and `modifiers` for what TypeScript adds.
- `SdmapJs.declared_functions/2`: the names of the functions that a script
  declares at its top level, read from its tokens only, so that scripts in
  page templates can be read.
- `SdmapJs.parse_expression/2` and `SdmapJs.parse_statements/2`: a parser for
  pieces of JavaScript, such as the code of event handlers, with byte
  offsets for every node and diagnostics with line and column. It parses
  and never runs code.
- `SdmapJs.Tree`: dotted names of chains, callees, arguments and constant
  strings.
- Limits for input size, nesting depth and tokens.

### Changed

- Renamed the Mix application `sdm_js` to `sdmap_js` and its modules from
  `SdmJs` to `SdmapJs`.
