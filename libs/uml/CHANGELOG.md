<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Changelog

All notable changes to `sdm_uml` are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- The UML diagram model built from a map: a component per artifact with its
  HTTP API, code, database, configuration, templates, jobs, files and
  libraries; a package diagram of the code and a class diagram per package,
  with stereotypes, members and relationships.
- Nested layout of the diagrams in integer units: inner diagrams drawn at
  1/4 of the size of the box around them, a layered layout with edges
  routed around boxes, and text shortened with "…" where it does not fit.
- Mermaid text of every diagram, with all names from the map written as
  entity codes.
