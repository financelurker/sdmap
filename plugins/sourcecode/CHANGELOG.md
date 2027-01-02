<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Changelog

All notable changes to `sdmap_source_code` are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- The connector reads the source code in a package of Hex (`.tar`), too.
- The connector delivers what describes the project and its libraries: `mix.exs`, `mix.lock`,
  `rebar.config`, `rebar.lock`, `hex_metadata.config` and `*.app.src`, also of each library in `deps`.
- Connector `source_code`: delivers the Elixir and Erlang source files of a project, so that the map of
  its release has the names of parameters, types and descriptions. It finds a built project in a
  folder (`detect/1`), which `sdmap add` uses.
