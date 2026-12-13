<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Changelog

All notable changes to `sdm_java_archive` are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- The ZIP reader, class file parser, descriptor and modified UTF-8 decoders,
  and properties reader, moved here from `sdm_jar` so that framework plugins
  can use them. Their modules are now named `SdmJavaArchive.*`.
- `SdmJavaArchive.Properties.keys/1` reads the keys of a `.properties` file
  as `java.util.Properties` does, without its values.
