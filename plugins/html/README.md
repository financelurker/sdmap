<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# HTML plugin (`sdmap_html_analyzer`)

Adds the user interfaces that the HTML documents and templates of an
artifact describe to the map, as the specification's
[User interfaces](../../spec/docs/data-model.md#user-interfaces) defines
them. It reads the HTML files that other analyzers report, such as `jar`
and `spring` in a JAR or `beam` in an Erlang/OTP release, through their
source, and parses them with [`sdmap_html`](../../libs/html/). HTML is
only parsed; nothing in it is executed or loaded.

| Plugin | Type | Does |
|---|---|---|
| `SdmapHtmlAnalyzer.Analyzer` | analyzer `html` (runs after the analyzers that report files) | Screens, areas and UI elements of each document, the interactions that links, forms and buttons offer and the requests they send, embedded code and diagnostics; hosts the dialects of HTML |

It applies when the map has an HTML file of an artifact (a `template` or
`resource_file` with the media type `text/html`). It knows no way of
packaging files: it opens each source once and reads each file by its
`path` through it (`SdmapSdk.Analyzer.file_reader/2`), so a JAR's
entries are read as the `jar` connector reads them, and the files of a
directory or a release are its items.

What it finds:

| Element or link | From |
|---|---|
| `screen` (`ui.kind` `page`), `represents` its `template`, or else its `resource_file` | each HTML file, except fragment documents, as a child of the element that holds the file (the artifact, or a library in it); key from the file; label from `<title>` |
| shared `area`, `includes` | fragments that a dialect names (such as Thymeleaf's `th:fragment`), and the screens and areas that show them |
| `area` | `form`, `nav`, `menu`, `dialog`, and the roles `navigation`, `menu`, `menubar`, `toolbar`, `dialog` |
| `ui_element` | links (`a`, `area` with `href`), buttons, fields, `select`, checkboxes and radio buttons, and other elements with an event handler a human triggers (`onclick`, `onchange`, `onsubmit` and others; kind `element`) |
| `interaction` (technology `web`), `offers` | each request a link or form sends to a path of the application, such as `GET /owners/find` |
| `operation` (technology `http`), `requests` | the same request, linked to the operation the application exposes, or created; a URL of another host is only requested |
| `embedded_code` | `<script>`, `<style>`, stylesheet links, `on…` and `style` attributes, `javascript:` URLs: positions only, never the code. The [`js` analyzer](../js/) reads the code of handlers |
| `presents`, `carries` | what dialects say about information: an element (or the screen or area around a node that is none) `presents` the fields of a class it shows, edits or shows the errors of; the interactions that a node (or what it holds) offers `carries` a class, such as a form's model object. Only to classes and data types in the map; links of the same ends are joined |
| `diagnostics` | `malformed_markup` and `limit_exceeded` (parser codes as detail), `script_not_analyzed` and `style_not_analyzed` (only if the build has no analyzer of the code's language, such as `js`), `external_resource`, `unresolved_address`, `unknown_dialect_attribute`, `unresolved_fragment` |

A form sends through each of its submit buttons (`formaction` and
`formmethod` win), or through itself without one; a hidden `_method`
input turns a POST into a PUT, PATCH or DELETE. A form without `action`
sends to the URL of its own page, and a relative URL depends on it; the
document does not know that URL, so both are `unresolved_address` until
a dialect resolves them.

The namespace of the interactions is the namespace of the `http`
operations that the artifact exposes (`spring.application.name` for
Spring), one offer per namespace; without them it is unknown.

## Dialects

Dialects such as Thymeleaf are hooks inside this analyzer
(`SdmapSdk.Dialect`, language `html`). Each document is parsed once; each
dialect that applies gets its tree, an `SdmapHtml.Document`, whose node
references are the nodes' `id`s (their index in document order), and
what earlier analyzers found. What they return (offers, addresses,
field bindings, marks, diagnostics, information, enrichments) becomes part of the
document's elements. The configuration's `dialects` member passes them
options. Dialects read other files of the document's source, such as a
message bundle, by their paths, only through the document's `read`
function.

A fragment that a dialect names is recorded once, as a shared area keyed
by the document's key and the fragment's name, and each screen or area that shows
it `includes` it, so a layout's navigation and its offers exist once. A
fragment document (one that only defines fragments, such as a layout) is
no screen; its first fragment `represents` its file. An include of a
fragment that the artifact does not define is `unresolved_fragment`. A
node whose address a dialect reports as `unresolved_address` sends no
request from its markup, because the dialect's expression decides it;
where another dialect replaces that address (such as
[`thymeleaf_spring`](../thymeleaf_spring/) with the URL of the page),
the node sends to the replacing address and has no `unresolved_address`.
A dialect's address may carry hints for the offer (`event`, `target`,
`swap`, as [`htmx`](../htmx/) does), or be requested without an offer
(an htmx request on `load`).

## Options

| Option | Default | Meaning |
|---|---|---|
| `exclude` | `["**/webjars/**"]` | Glob patterns of document keys (the keys of the files, such as paths below the classpath root) to leave out, such as third-party resources; `*` within a segment, `**` any number of segments, `?` one character |

The limits for reading a JAR are those of its connector.

## License

[AGPL-3.0-only](LICENSES/AGPL-3.0-only.txt)
