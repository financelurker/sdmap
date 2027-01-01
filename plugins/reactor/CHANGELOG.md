<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Changelog

All notable changes to `sdmap_reactor` are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- Says that a `Mono` holds one value and a `Flux` many, in the attribute
  `containers` of the artifact, also for code that only names these types.
- Analyzer `reactor`: marks the chains of operators that Java code writes
  with Reactor's `Mono` and `Flux` as steps `chain` of a method.

### Fixed

- Code that the analyzer fails on leaves out only the control flow of its method, with the
  error `unreadable_code`. It ended the analyzer.
