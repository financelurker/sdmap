<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Changelog

All notable changes to `sdm_jar` are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- Connector `jar`: delivers a JAR file for the snapshot, checking a pinned
  `sha256:` revision.
- Analyzer `jar`: reads plain, Spring Boot and WAR layouts; finds the
  artifact, bundled libraries with Maven coordinates, packages, classes,
  methods, annotations and fields, `calls` (including into lambda bodies)
  and `references` between the artifact's own code.
- Defensive in-memory ZIP reader with limits against oversized archives and
  decompression bombs, and a class file parser that reports malformed input
  instead of failing.
