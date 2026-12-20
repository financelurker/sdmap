<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Changelog

All notable changes to `sdmap_xml` are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- `SdmapXml.parse/1`, `SdmapXml.children/2` and `SdmapXml.child_text/2`: the
  reader of untrusted XML documents that `sdmap_spring` had as
  `SdmapSpring.Xml`, now shared with `sdmap_jpa`. It refuses entity
  declarations, never loads external entities or DTDs, and limits depth
  and element count.

### Changed

- Renamed the Mix application `sdm_xml` to `sdmap_xml` and its modules from
  `SdmXml` to `SdmapXml`.
