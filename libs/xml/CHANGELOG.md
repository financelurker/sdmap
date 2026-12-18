<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Changelog

All notable changes to `sdm_xml` are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- `SdmXml.parse/1`, `SdmXml.children/2` and `SdmXml.child_text/2`: the
  reader of untrusted XML documents that `sdm_spring` had as
  `SdmSpring.Xml`, now shared with `sdm_jpa`. It refuses entity
  declarations, never loads external entities or DTDs, and limits depth
  and element count.
