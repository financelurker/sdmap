<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Changelog

All notable changes to `sdmap_htmx` are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- Dialect `htmx` of the analyzer `html`: the requests of `hx-get`,
  `hx-post`, `hx-put`, `hx-patch` and `hx-delete` (also `data-hx-`), as
  addresses that replace the element's own, with the event of
  `hx-trigger` (or htmx's default) and the inherited `hx-target` and
  `hx-swap` as hints of the offers. A node triggered only by `load`,
  `revealed`, `intersect` or `every` requests and offers nothing.
  Diagnostics `unresolved_address`, `script_not_analyzed` (for `hx-on`)
  and `unknown_dialect_attribute`.

### Changed

- Renamed the Mix application `sdm_htmx` to `sdmap_htmx` and its modules from
  `SdmHtmx` to `SdmapHtmx`.
