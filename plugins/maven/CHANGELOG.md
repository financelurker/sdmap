<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Changelog

All notable changes to `sdmap_maven_analyzer` are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- The connector finds a Maven project in a folder (`detect/1`), which
  `sdmap add` uses.
- Libraries are linked to what they need in turn and have the licenses that
  their POMs name. A bundled library in another version than the POMs give
  is the warning `other_version`.
- Dependencies: each module is linked to what its POM declares or
  inherits, and bundled libraries without Maven coordinates get them from
  the POMs. Parents and BOMs come from the local Maven repository (option
  `repository`, by default `~/.m2/repository`) into the snapshot.
- Connector `maven`: delivers the POMs of a Maven project and the built
  artifact of each module as a part of the source.
- Analyzer `maven`: says of each artifact which module it is and which
  profiles it can be built with, and shows modules that were not built.
