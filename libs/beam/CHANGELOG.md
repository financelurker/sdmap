<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Changelog

All notable changes to `sdmap_beam` are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- `SdmapBeam.Module.read/1`: the name, language, kind, behaviours,
  exported functions and macros, and source file of the module of a BEAM
  file, as the specification's "Attributes of BEAM elements" describes
  them.
- Readers of the chunks of a BEAM file (`SdmapBeam.Chunks`), its atom
  table (`SdmapBeam.Atoms`), exports (`SdmapBeam.Exports`) and source
  files (`SdmapBeam.Lines`), of Erlang's external term format
  (`SdmapBeam.Term`) and of Erlang terms written as text, as in `.app`
  and `.rel` files (`SdmapBeam.TermText`). They create no atoms and limit
  sizes and nesting.
