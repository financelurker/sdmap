<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Changelog

All notable changes to `sdmap_aspectj` are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- `SdmapAspectJ.Pointcut`: a parser (`parse/1`), printer (`print/1`) and
  matcher (`match/3`) for AspectJ pointcut expressions as Spring AOP
  reads them: `execution`, `within`, `@annotation`, `@within`,
  `@target`, `bean`, `this`, `target`, `args`, `@args`, named pointcuts
  (resolved by the caller, with cycle detection), `&&`, `||`, `!` and
  their word forms. Run-time designators give `:maybe`; `cflow`, `if()`
  and designators that Spring AOP does not support give
  `{:unresolved, reason}`. Expressions are limited to 4096 bytes and 32
  levels.

### Changed

- Renamed the Mix application `sdm_aspectj` to `sdmap_aspectj` and its modules from
  `SdmAspectj` to `SdmapAspectj`.
