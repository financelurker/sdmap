<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Changelog

All notable changes to `sdmap_lifecycle` are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- `SdmapLifecycle.Report` says these results in words, the same for every
  output.
- `SdmapLifecycle.usage/4` finds what the entries of a map do to its stored
  data: the kinds of access, how they change the values of a field, and which
  values they need before.
