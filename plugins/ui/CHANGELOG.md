<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Changelog

All notable changes to `sdm_ui` are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- Analyzer `ui`: the flow of the interactions of user interfaces, for
  every technology alike. An interaction `leads_to` the screens and areas
  that represent the templates which the code serving its requests
  renders (the same contract id, or overlapping address patterns), with
  the outcome `unspecified` and `heuristic: true`. Requests to the
  application that no code of the map serves become `unserved_request`
  diagnostics at the nearest screen or area. Unresolved addresses stay
  open.
