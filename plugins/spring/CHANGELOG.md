<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Changelog

All notable changes to `sdm_spring` are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- Analyzer `spring`, building on the `jar` analyzer: HTTP endpoints,
  configuration keys (never values), database tables from schema files,
  templates, scheduled jobs and other files; `exposes`, `reads_config`,
  `injects`, `schedules` and heuristic `renders` links; the layer `spring`
  and the attribute `spring` (stereotypes, method roles) on Java elements.
- Configuration keys from `application.yml`, `application-<profile>.yml`
  and their `.yaml` forms, read by the new key-only reader `SdmSpring.Yaml`;
  skipped lines are reported as `skipped_yaml_line`.
