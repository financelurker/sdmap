<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Changelog

All notable changes to `sdmap_spel` are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- `SdmapSpel.parse/2`: a parser for the Spring Expression Language with
  the grammar and precedence of Spring's `SpelExpressionParser`, byte
  offsets for every node and diagnostics with line and column. It parses
  and never evaluates.
- `SdmapSpel.parse_template/2`: text with `#{…}` expressions and Spring
  property placeholders `${key:default}`, tolerant of broken expressions.
- `SdmapSpel.Tree`: preorder walk, property paths, references and the
  methods that an expression calls (`calls/1`).
- Limits for input size, nesting depth and tokens.

### Changed

- Renamed the Mix application `sdm_spel` to `sdmap_spel` and its modules from
  `SdmSpel` to `SdmapSpel`.
