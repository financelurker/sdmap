<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Changelog

All notable changes to `sdm_java_io` are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- File access through Apache Commons IO (`FileUtils`) and Guava
  (`com.google.common.io.Files`), found in the bytecode like the JDK's.

- Analyzer `java_io`: the files and folders that code reads and writes
  through `java.io`, `java.nio.file.Files`, file channels (by their
  `StandardOpenOption`s) and ZIP and JAR archives, as `dataset` contracts of
  the technology `file` (namespace `null`), linked by `reads` and `writes`
  with `heuristic: true` and the source `lines`. Paths are read from the
  bytecode with `SdmJavaArchive.Addresses`, fields through their `@Value`
  expression, parameters through the callers; placeholders are resolved
  per profile (`resolved_from`). A path without a constant segment gives
  the warning `unresolved_file_path`.
