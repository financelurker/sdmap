<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Changelog

All notable changes to `sdmap_thymeleaf_spring` are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Changed

- Renamed the Mix application `sdm_thymeleaf_spring` to `sdmap_thymeleaf_spring` and its modules from
  `SdmThymeleafSpring` to `SdmapThymeleafSpring`.

### Fixed

- The map is read once for all pages instead of once for each page, so
  that the time for an application with many pages grows with its size.
- A `<label>` with `th:for` of a text literal gives its text to the
  field whose `th:field` binds that name, as Thymeleaf writes the
  field's id.
- A form's messages of the object as a whole (`th:errors="*{*}"`,
  `*{all}`, `*{global}`, `#fields.allErrors()`, `#fields.globalErrors()`,
  `#fields.errors('*')`) are recorded as `presents` with `object_errors`,
  so the map no longer says such a form shows no validation errors.

### Added

- Dialect `thymeleaf_spring` of the analyzer `html`, for templates of
  Spring MVC: forms without action and relative URLs are resolved
  against the URLs of the page that the controllers show it at;
  `th:object` and `th:field` lead to the model's classes and fields
  (`carries`, `presents` with `edits`); `th:text` shows fields, through
  `th:each` too; `th:errors`, `th:errorclass` and `#fields.hasErrors`
  show validation errors (`presents` with `errors`); message keys get
  their texts from `spring.messages.basename`. Expressions are parsed
  with `sdmap_spel`, never evaluated.
