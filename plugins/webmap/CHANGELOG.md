<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Changelog

All notable changes to `sdm_webmap` are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- Output `webmap`: a static, offline web page that shows the map like a
  geographic map, with zoom levels from the artifact down to methods, layers
  to show and hide, search, and a details panel with links.
- Deterministic squarified treemap layout with integer coordinates.
- Bundles Leaflet 1.9.4 (BSD-2-Clause).
- Shows the attributes of endpoints, configuration keys, tables, templates,
  jobs and files, and the `spring` attribute; draws links found by a
  heuristic dashed and marks them in the details panel.
