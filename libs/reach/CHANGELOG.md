<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Changelog

All notable changes to `sdmap_reach` are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- `stub_address/3`: the gRPC method that a call of a stub method makes,
  used by `SdmapUml.Requests` and the core's abstract chain alike.
- `SdmapReach`, moved from the core (`SdmapCore.Query.Reach`) so that outputs
  follow a call to its handler by the same rules as the query: `from/2`,
  `to/2`, `ends?/2` and `contract_id/1` as before, `offerers/2` for the
  code that offers a contract, and `access/2` for a map given as lists.

### Changed

- Renamed the Mix application `sdm_reach` to `sdmap_reach` and its modules from
  `SdmReach` to `SdmapReach`.
