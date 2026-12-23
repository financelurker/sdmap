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

- Dependencies: each module is linked to what its POM declares or
  inherits, and bundled libraries without Maven coordinates get them from
  the POMs. Parents and BOMs come from the local Maven repository (option
  `repository`, by default `~/.m2/repository`) into the snapshot.
- Connector `maven`: delivers the POMs of a Maven project and the built
  artifact of each module as a part of the source.
- Analyzer `maven`: says of each artifact which module it is and which
  profiles it can be built with, and shows modules that were not built.
