<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Changelog

All notable changes to `sdmap_npm` are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- Connector `npm`: the applications and libraries of Angular, Nx and the workspaces of npm,
  yarn and pnpm, each with its code, or the code in the source maps of a build.
- Analyzer `npm`: an artifact for each of them that says how it is built, and the packages it
  needs in the versions of the lock file.
- The code of an application starts with the `scripts` of its page too.
