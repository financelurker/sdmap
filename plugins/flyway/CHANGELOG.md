<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Changelog

All notable changes to `sdmap_flyway` are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- `shape` on tables, for viewers.
- Analyzer `flyway`: applies an artifact's Flyway migrations in Flyway's
  order and adds the resulting tables (`dataset`) and stored routines
  (`db_routine` with an `operation` of the concept `call`), with
  `exposes`, `reads` and `writes` links.

### Changed

- Tables and stored routines are named without their schema (`orders`
  instead of `shop.orders`), as the specification asks of the name of a
  contract. Keys, ids and the attributes `contract` and `sql` hold the
  schema as before.
- Renamed the Mix application `sdm_flyway` to `sdmap_flyway` and its modules from
  `SdmFlyway` to `SdmapFlyway`.
