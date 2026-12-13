<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Changelog

All notable changes to `sdm_jar` are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Changed

- The ZIP reader, class file parser and properties reader moved to the
  library `sdm_java_archive` (`libs/java_archive`), so that framework
  plugins can use them. `SdmJar.Zip`, `SdmJar.ClassFile`,
  `SdmJar.Descriptor`, `SdmJar.ModifiedUtf8` and `SdmJar.Properties` are now
  `SdmJavaArchive.*`. The analyzer's results are unchanged.

### Added

- `calls` links carry the attribute `order`: the rank of the call among the
  caller's calls, by first occurrence in its bytecode.
- The artifact's attribute `spring_boot_version`, from the manifest's
  `Spring-Boot-Version`.

- Connector `jar`: delivers a JAR file for the snapshot, checking a pinned
  `sha256:` revision.
- Analyzer `jar`: reads plain, Spring Boot and WAR layouts; finds the
  artifact, bundled libraries with Maven coordinates, packages, classes,
  methods, annotations and fields, `calls` (including into lambda bodies)
  and `references` between the artifact's own code.
- Defensive in-memory ZIP reader with limits against oversized archives and
  decompression bombs, and a class file parser that reports malformed input
  instead of failing.
- The analyzer applies when there is a source of type `jar`, so it starts
  without being listed in the configuration.
