<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Changelog

All notable changes to `sdmap_neo4j` are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- The classes that Neo4j-OGM stores as nodes are entities (`stored_as`),
  also those below an annotated class.
- Analyzer `neo4j`: the nodes, relationships and procedures of a Neo4j
  database that code reads, writes and calls through the Neo4j Java driver.
- Neo4j-OGM: `maps` links from its classes to what they are stored as, and
  what the methods of its `Session` read and write, relationships
  included.
