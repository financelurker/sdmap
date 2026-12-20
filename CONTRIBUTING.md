<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Contributing

Thank you for your interest in Software Documentation Map.

**External contributions are not accepted yet.** SDMap is dual licensed, so
every contribution needs a signed Contributor License Agreement (CLA) that
allows commercial relicensing. The CLA process is not set up yet. Until it is,
please open an issue instead of a pull request.

## Conventions

- One topic per branch and pull request. Branch names start with `feat/`,
  `fix/`, `chore/`, `docs/` or `refactor/`.
- Code, comments, docs and commit messages are in English.
- Every source file starts with an SPDX header that matches its folder (see
  the license table in the [README](README.md)). Files without comment
  syntax, such as JSON, get their license from an annotation in
  [`REUSE.toml`](REUSE.toml) instead.
- Third-party files copied into the repository go into a folder named
  `vendor/`, keep their license and notices, and are annotated in
  `REUSE.toml`. Their license must be on the same allowlist as dependencies.
- Every user-visible change adds an entry under `## [Unreleased]` in the
  changelog of the affected package.
- New dependencies must use MIT, Apache-2.0, BSD or ISC licenses and need the
  maintainer's approval.
