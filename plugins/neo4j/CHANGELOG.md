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

- The Cypher that a caller in another JAR of the map gives is found.
- The Cypher of a call of a branch (`eu ? a : b`),
  a lambda, a method's result, a field, a collection or a call through an
  interface or an inherited method is found as well, not only one that is
  given as a constant or by the callers.
- The classes that Neo4j-OGM stores as nodes are entities (`stored_as`),
  also those below an annotated class.
- Analyzer `neo4j`: the nodes, relationships and procedures of a Neo4j
  database that code reads, writes and calls through the Neo4j Java driver.
- Neo4j-OGM: `maps` links from its classes to what they are stored as, and
  what the methods of its `Session` read and write, relationships
  included.

### Changed

- Links no longer carry `heuristic` for
  queries and mapped classes that the code tells.
- What a query says belongs to the method that decides it: a label that a
  caller passes is linked from the caller, not from the method that runs
  the query.

### Fixed

- Code that the analyzer fails on leaves out only the control flow of its method, with the
  error `unreadable_code`. It ended the analyzer.
- A method that hands Cypher on to code that may not run it
  (`if (on) session.run(cypher);`) has its links as `runs: possible`. Before,
  they looked sure.
