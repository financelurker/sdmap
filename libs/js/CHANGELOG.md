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

- `SdmapJs.declared_functions/2`: the names of the functions that a script
  declares at its top level, read from its tokens only, so that whole
  programs can be read without parsing them.
- `SdmapJs.parse_expression/2` and `SdmapJs.parse_statements/2`: a parser for
  JavaScript expressions and the simple statement lists of event
  handlers, with byte offsets for every node and diagnostics with line
  and column. It parses and never runs code; what it does not read is
  `unsupported_syntax`.
- `SdmapJs.Tree`: preorder walk, dotted names of chains, callees,
  arguments and constant strings.
- Limits for input size, nesting depth and tokens.

### Changed

- Renamed the Mix application `sdm_js` to `sdmap_js` and its modules from
  `SdmJs` to `SdmapJs`.
