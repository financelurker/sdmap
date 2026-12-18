<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Changelog

All notable changes to `sdm_html_analyzer` are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- Analyzer `html`: screens, areas and UI elements of the HTML documents
  and templates of an artifact, the `web` interactions that links, forms
  and buttons offer, `requests` links to the `http` operations they send
  to, embedded code (positions only) and diagnostics, with the option
  `exclude` for third-party resources (default `**/webjars/**`).
- Hosts the dialects of HTML (`SdmSdk.Dialect`): runs them on each
  document in their fixed order and builds what they recognize into the
  elements; reports `unknown_dialect_attribute` for the attributes of a
  dialect that recognized nothing in a document.
