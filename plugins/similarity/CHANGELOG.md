<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Changelog

All notable changes to `sdmap_similarity` are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- The warning `limit_exceeded` says how many structures have more fields or more
  candidates than are compared.
- Nodes and relationships of a graph database are structures, with their
  properties as fields.
- Inferencer `match` (`SdmapSimilarity.Match`): rates each `matches` link
  with a value from 0 to 100 by fixed rules (its basis, the constant
  segments both paths share, a shared namespace, how many candidates the
  contracts have), as inferences of kind `match` with method
  `pattern_rules`.
- Families: groups of at least three structures that hold the same data,
  joined by the estimated pairs and by `maps` and `copies` links, as
  inferences of kind `family` with their `meanings` (the fields of each
  structure that hold one meaning).

- Inferencer `similarity`: estimates which data structures (Java data
  classes and records, tables, Protocol Buffers messages) hold the same
  data, by schema matching of their field names and types, as inferences
  of kind `similar` with the field pairs.

### Changed

- Renamed the Mix application `sdm_similarity` to `sdmap_similarity` and its modules from
  `SdmSimilarity` to `SdmapSimilarity`.
