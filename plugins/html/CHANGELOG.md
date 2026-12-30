<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Changelog

All notable changes to `sdmap_html_analyzer` are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Changed

- A URL to `localhost` or a loopback address names no service any more: its `namespace`
  stays empty.
- Dialects are asked whether they apply, and prepare, once for all pages
  instead of for each page.
- The analyzer reads the HTML files that any analyzer reports (`template`
  and `resource_file` with the media type `text/html`) through their
  source, and knows no packaging: it no longer requires `jar` and reads
  JARs no more itself, so the HTML files of other sources, such as the
  `priv/` files of an Erlang/OTP release, become screens too. A screen
  is a child of the element that holds its file (the artifact or a
  library) and represents its template, or else its resource file. The
  location of `dialect_failed` names the file's path as its item.

### Removed

- The options `max_entries`, `max_entry_size`, `max_total_size` and
  `max_ratio`: a JAR is read within the limits of its connector.

### Added

- The analyzer reports its progress over the sources through `progress`
  in its input, and over the templates of each through `nested`, for the
  progress bars of `sdmap run`; its result does not depend on it.

### Fixed

- The label of a field from a `<label>` around it leaves out the field's
  own text: a `select` inside its label is no longer named by its
  options too.
- A text with bytes that could not be decoded (U+FFFD), such as that of a
  page in an encoding SDMap does not read, is no label or title: the
  element keeps its neutral name instead of a garbled one, and the
  page's diagnostics tell why.
- Fragments that a dialect expands into a page are analyzed as part of
  it and located in the file they come from; the label of a link or
  button uses the label a dialect gives an element in its text, such as
  a message's text.
- A document that a dialect reads as a template with `/>` closing every
  element (such as a Thymeleaf template) is parsed that way: no wrong
  nesting and no `malformed_markup` for `<a … />` or `<th:block … />`.
- Each fragment of a fragment document `represents` its file, not only
  the first one.
- The `object_errors` of a dialect's `presents` reach the `presents` link.
- What a dialect says a form `carries` goes only to the interactions that
  send the form (the form and its submit buttons), no longer to a link
  or another button inside the form.
- A text that a dialect marks as built at run time (`dynamic_text`, such
  as a Thymeleaf inline expression) is no longer taken as the label.

### Added

- An element with an event handler that a human triggers (`onclick`,
  `onchange`, `onsubmit` and others) is a UI element of the kind
  `element`, so that the `js` analyzer can add what the handler offers.
- `embedded_code` is reported as `script_not_analyzed` or
  `style_not_analyzed` only if the build has no analyzer of its language
  (`SdmapSdk.Analyzer.Input` `analyzers`); with the `js` analyzer, that
  analyzer reports what it cannot read.
- Addresses of dialects carry hints (`event`, `target`, `swap`) for their
  `offers` links, and may be requested without being offered
  (`SdmapSdk.Dialect.Address` `offer: false`).
- Information of dialects: a node that `presents` fields becomes a
  `presents` link of its element (or of the screen or area around it),
  and a node that carries a class makes each interaction offered by it,
  or by what it holds, `carries` that class. Links to classes and data
  types that are not in the map are left out; links of the same ends are
  joined.
- Fragments and includes of dialects: a fragment becomes a shared area,
  a screen or area that shows it `includes` it, and a fragment document
  (such as a layout) has no screen of its own; an include of a fragment
  the artifact does not define is the diagnostic `unresolved_fragment`.
  Dialects get the document's key and read other files of the artifact
  through the document.

### Changed

- Renamed the Mix application `sdm_html_analyzer` to `sdmap_html_analyzer` and its modules from
  `SdmHtmlAnalyzer` to `SdmapHtmlAnalyzer`.

- An address that a dialect replaces is no `unresolved_address` of the
  node any more, even if another dialect could not resolve it.
- An element without `id`, `name` or field binding is named by the
  message key of its label (`link menu.findOwners`) before the label
  itself, so that a changed text in a message bundle changes no key.
  Keys, and so ids, of such elements change.
- A form whose address a dialect replaces offers it through its submit
  buttons only, not also itself; a node whose address a dialect reports
  as `unresolved_address` sends no request from its markup.

- Analyzer `html`: screens, areas and UI elements of the HTML documents
  and templates of an artifact, the `web` interactions that links, forms
  and buttons offer, `requests` links to the `http` operations they send
  to, embedded code (positions only) and diagnostics, with the option
  `exclude` for third-party resources (default `**/webjars/**`).
- Hosts the dialects of HTML (`SdmapSdk.Dialect`): runs them on each
  document in their fixed order and builds what they recognize into the
  elements; reports `unknown_dialect_attribute` for the attributes of a
  dialect that recognized nothing in a document.
