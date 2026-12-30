<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Changelog

All notable changes to `sdmap_cypher` are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Changed

- `SdmapCypher.Contracts` no longer marks an access as `heuristic`.
- `SdmapCypher.Contracts.contribution/3` keeps `runs: possible` of a link if
  each access it joins has it.
- `SdmapCypher.Contracts.contribution/3` keeps the `nodes` of the accesses it
  joins.

### Added

- `SdmapCypher.Contracts.contribution/3` keeps the `lines` of the links
  it joins: the source lines of the calls at which an access was found.

- `SdmapCypher.uses/1`: the labels, relationship types and procedures
  that a Cypher query reads, writes and calls, with their properties and
  the ends of relationships.
- `SdmapCypher.Contracts`: the `dataset` of a label or relationship type
  and the `operation` of a procedure (technology `neo4j`), from the facts
  of queries and classes, with the links of what uses them, and `split/2` for what
  an earlier analyzer already found.
- `SdmapCypher.Model`: what the entities of an object-graph mapper are
  stored as, and what their relationships reach.
