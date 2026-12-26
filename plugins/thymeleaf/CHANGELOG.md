<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Changelog

All notable changes to `sdmap_thymeleaf` are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Fixed

- The map is read once for all pages instead of once for each page, so
  that the time for an application with many pages grows with its size.
- A fragment's template is found by its view name among the map's
  templates before `prefix` and `suffix` are used, and those templates
  are parsed with `/>` closing every element, so that templates below
  another `spring.thymeleaf.prefix` include their layout.
- A fragment that `th:replace` or `th:insert` calls with constant
  arguments (text literals, message expressions) is put in place of the
  call with the arguments in place of its parameters, so that the pet
  clinic's navigation shows Home, Find Owners, Veterinarians and Error
  with their addresses, and its forms show named and labelled fields. A
  `th:switch` of a constant keeps only its matching case. A link built
  only from the parameters of the fragment around it is no longer an
  unresolved address.
- Templates (below `prefix`, with `suffix`) are parsed with `/>` closing
  every element, as Thymeleaf's parser does.
- The assignments of `th:attr` (such as `href=@{…}`) count as the
  attributes they set; one written as its own attribute wins.
- A link path written as one text literal (`@{'/vets.html?page=1'}`) is
  resolved instead of reported as `unresolved_address`.
- Inline expressions (`[[…]]`, `[(…)]`) in the text of a link or button
  are no longer taken as its label: only the constant rest, if any, is,
  unless `th:inline="none"`.

### Added

- Dialect `thymeleaf` of the analyzer `html`: addresses of link
  expressions (`th:href`, `th:action`, `th:formaction`, with
  `th:method`), bindings by name (`th:object`, `th:field`), fragments and
  includes (`th:fragment`, `th:replace`, `th:insert`), conditional and
  repeated nodes (`th:if`, `th:unless`, `th:case`, `th:each`), message
  keys with their texts from the default bundle, fragment documents, and
  the diagnostics `unresolved_address`, `unresolved_fragment`,
  `script_not_analyzed` and `unknown_dialect_attribute`. Options
  `prefix`, `suffix` and `messages`.

### Changed

- Renamed the Mix application `sdm_thymeleaf` to `sdmap_thymeleaf` and its modules from
  `SdmThymeleaf` to `SdmapThymeleaf`.

- A message key that the bundle does not have gets no `label`, instead of
  the key as its label, so that the integration with Spring can give the
  text from `spring.messages.basename`.

