<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Changelog

All notable changes to `sdm_json` are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Removed

- Elements in `map.json` no longer have `visibility`, and the document
  holds the whole map: SDMap has no visibility levels any more.

### Added

- `map.json` has the map's `inferencers` and `inferences` (estimates,
  apart from the facts) if the configuration lists inferencers.

- Output `json`: the map as one canonical JSON document, `map.json`, in the
  form of the specification's map schema.
- `map.json` lists the analyzers of the build with their version and status.
