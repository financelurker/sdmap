<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Changelog

All notable changes to `sdmap_map_references` are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Changed

- Renamed the Mix application `sdm_map` to `sdmap_map_references` and its
  modules from `SdmMap` to `SdmapMapReferences`; the project moved from
  `plugins/sdm_map` to `plugins/map_references`.

- Renamed from SDM to SDMap: the connector and analyzer have the type
  `sdmap`; sources of type `sdm_map` are no longer recognized.

### Removed

- Bundled elements no longer carry a visibility level, and the source's
  `visibility` no longer exists.

### Added

- A library whose code comes from a referenced map gets the `containers`
  of that map's artifact.
- Connector `sdmap`: delivers the map of another project, named by a path
  to its `map.json` or to the directory that holds it, with the option
  `include` (`reference` or `bundle`).
- Analyzer `sdmap`: matches such a map to a `library` element by purl and
  SHA-256, records the reference in the library's attribute `map`, and with
  `include` `bundle` bundles the referenced map's elements below the
  library.
- The analyzer applies when there is a source of type `sdmap`.

### Fixed

- A map bundled with `"include": "bundle"` whose code has `calls`,
  `copies`, `implements`, `overrides` or `references` links no longer
  stops the analyzer with `invalid_contribution`: it provides these links.
