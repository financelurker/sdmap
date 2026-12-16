<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Changelog

All notable changes to `sdm_jpa` are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- `maps` links carry `fields`: each mapped field of the entity and its
  column (for a to-one relation, its join column), sorted by field.
- Analyzer `jpa`: links JPA entities (Jakarta and `javax` Persistence) to
  their tables with `maps` and creates the tables that no earlier analyzer
  found. Table and column names follow the physical naming strategy from
  the application's configuration, the option `naming`, or the platform's
  default.
