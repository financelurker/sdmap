<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Changelog

All notable changes to `sdmap_spring_config` are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- `SdmapSpringConfig.asked/2`: the setting that a call such as `environment.getProperty("…")`
  asks for, `expression/1`: the text or the setting that a `@Value` gives, and
  `Values.texts/2`: a text with its settings filled in, one for each distinct value.
- `SdmapSpringConfig.Http`: the requests that a followed URL and method stand for, with
  their placeholders resolved. The Spring and the Java analyzer both read them there.
- `SdmapSpringConfig.Values` gives a module the configuration of the applications that
  bundle it (`applications/4`, `bundled/2`, `used/2`), each with its own profiles
  (`profile_name/1`).
- `SdmapSpringConfig.Kafka` gives the cluster that bootstrap servers name (moved from
  the `spring` plugin).
- `SdmapSpringConfig`, `SdmapSpringConfig.Values` and `SdmapSpringConfig.Yaml`,
  moved from the `spring` plugin (`SdmapSpring.Config`,
  `SdmapSpring.ConfigValues`, `SdmapSpring.Yaml`).
- `SdmapSpringConfig.Values` reads the configuration files of an artifact and those that
  it bundles (`read_artifacts/4`), and gives the
  namespaces of the application's own contracts (`namespace/2`,
  `namespaces/1`) and where a part of a contract came from
  (`resolved_from/2`), as the plugins `grpc_spring`, `java_io`, `jpa`,
  `lognet_grpc` and `spring` did on their own.

### Changed

- `SdmapSpringConfig.Yaml` reads files with the new library `sdmap_yaml`; its results are the
  same.
- Renamed the Mix application `sdm_spring_config` to `sdmap_spring_config` and its modules from
  `SdmSpringConfig` to `SdmapSpringConfig`.
