<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Changelog

All notable changes to `sdmap_maven` are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- `SdmapMaven.Resolution`: what the dependencies of a module need in turn,
  as Maven resolves it, with their licenses. A version range is an unknown
  version.
- `SdmapMaven.Project` returns the dependencies of each module, and reads
  parents and BOMs outside the project with the option `repository`.
- `SdmapMaven.Pom` reads a POM, and `SdmapMaven.Project` finds the modules
  of a project with their coordinates, build folder, artifact name and
  profiles, without running Maven.
