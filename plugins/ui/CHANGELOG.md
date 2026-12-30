<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Changelog

All notable changes to `sdmap_ui` are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- The analyzer reports its progress over the interactions of the map
  through `progress` in its input, for the progress bar of `sdmap run`;
  its result does not depend on it.

### Changed

- Outcomes and `leads_to` carry `heuristic` only where the outcome or its target is a guess.
- Redirects and requests look up the operations that their addresses meet
  instead of comparing them with each operation, so that applications with
  many pages are analyzed faster. The result stays the same.
- Renamed the Mix application `sdm_ui` to `sdmap_ui` and its modules from
  `SdmUi` to `SdmapUi`.

### Fixed

- Redirects are followed once per path and not again for each method
  that serves it. When many methods serve the same paths, such as several
  copies of an application in one map, the analyzer took minutes; with
  12 copies of the pet clinic it now takes 0.2 s instead of 75 s, with
  the same result.
- A request whose constant path segment does not fit the typed path
  variable of the only pattern that would serve it, such as
  `GET /owners/new` for `/owners/{ownerId}` with an `int`, is no longer
  served by that code and leads nowhere; it is an `unserved_request`.

### Added

- Outcomes from the views of the serving code (`spring.views`): each
  view's `ok` or `error` leads to the screens that show the templates of
  its view name; a redirect or a forward to the screens that the code
  serving `GET` of its path shows on success (at most 3 redirects deep);
  an error from a check of the binding (`hasErrors()`, `rejectValue(…)`)
  has validation feedback from the backend. Code without views keeps the
  outcome `unspecified`.
- Analyzer `ui`: the flow of the interactions of user interfaces, for
  every technology alike. An interaction `leads_to` the screens and areas
  that represent the templates which the code serving its requests
  renders (the same contract id, or overlapping address patterns), with
  the outcome `unspecified` and `heuristic: true`. Requests to the
  application that no code of the map serves become `unserved_request`
  diagnostics at the nearest screen or area. Unresolved addresses stay
  open.
