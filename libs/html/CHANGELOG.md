<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Changelog

All notable changes to `sdmap_html` are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- `SdmapHtml.Tree.parents/1` and `ancestors/2` tell what a node is in.
- `SdmapHtml.Element` has an `origin`: the path of the file an element was
  copied in from by a template engine's expansion, and
  `SdmapHtml.Tree.renumber/1` gives the node ids again in document order
  after such a change.
- `SdmapHtml.parse/2` takes `self_closing: :all`: `/>` closes every element,
  as template engines such as Thymeleaf read it, and is no diagnostic.
- `SdmapHtml.Url`: splits URLs into scheme, host and path and resolves
  paths of the application, moved here from the HTML analyzer so that the
  analyzers of the dialects and of JavaScript share it.
- `SdmapHtml.parse/2`: a tolerant HTML parser with a tokenizer following
  the WHATWG HTML standard and a simplified tree (void and raw text
  elements, implied end tags, end tag scopes, SVG and MathML), with line,
  column and byte offset for every node and attribute, and diagnostics
  instead of errors for broken markup.
- Encoding detection (`SdmapHtml.Encoding`): byte order mark, an encoding
  given by the caller, `<meta charset>`; UTF-8, windows-1252,
  ISO-8859-15, UTF-16LE and UTF-16BE.
- Limits for input size, depth, attributes, nodes, character references
  and diagnostics.
- `SdmapHtml.Tree`: nodes in document order, elements by name,
  attributes and text.
- The table of named character references, from the npm package
  `entities` 3.0.1 (BSD-2-Clause), in `vendor/entities/`.

### Changed

- Renamed the Mix application `sdm_html` to `sdmap_html` and its modules from
  `SdmHtml` to `SdmapHtml`.
