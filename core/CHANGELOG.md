<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Changelog

All notable changes to `sdm_core` are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- Views: outputs get the configured `views`, or the default views
  `augmented` (all abstractions, if the map has any) and `code`, with their
  layers and abstractions resolved (`SdmCore.Build.views/3`). A configured
  view whose layers no element has is reported as warning `empty_view`,
  one that names an abstraction no representing element has as warning
  `unknown_abstraction`.
- The visibility filter hides an element that represents others unless all
  of them are visible, along whole chains of representers.

- `SdmCore.build_map/2` and `SdmCore.Build.map/2`: the map of a build
  without rendering outputs; `SdmCore.Build.filter/4` is public, for
  callers that show the map at a visibility level.
- Initial project skeleton.
- Loading and validation of the project configuration, with errors that
  point into the file.
- Snapshots: content-addressed blobs, a canonical manifest with provenance,
  integrity checks on read, and pruning of unreferenced blobs.
- Acquire: runs connectors per source, honors the `frozen`, `pinned` and
  `refreshed` modes, and keeps a failing source's previous entry.
- Build: runs analyzers in dependency order with isolated failures, checks
  every contribution, assigns visibility per source, validates the map
  against the specification, and renders each output filtered to its
  `max_visibility`.
- Output directories are replaced completely on each build, but only if SDM
  created them.
- Build applies the enrichments of analyzers to elements of earlier
  analyzers. A contribution whose enrichments name an unknown element, have
  an invalid layer name, or set an attribute that the element already has
  (or that two enrichments set) is reported and left out.
- Build keeps a visibility level that an analyzer set on an element if it is
  more restrictive than the level of the element's source; a level the
  configuration does not know counts as its most restrictive level.
- Analyzers with `"enabled": false` in the configuration do not run. The map
  lists each configured analyzer with the version of its plugin and its
  status (`ran`, `failed`, `skipped` or `excluded`), and outputs get the
  list in `SdmSdk.Output.Input`.
- Analyzers start on their own: every analyzer of the plugins is a
  candidate, and one that the configuration does not list runs when it
  applies to what earlier analyzers found. The map lists every analyzer,
  with the status `not_applicable` for those that did not apply.
