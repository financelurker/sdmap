<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# HTML plugin (`sdmap_html_analyzer`)

Adds the user interfaces that the HTML documents and templates of an
artifact describe to the map, as the specification's
[User interfaces](../../spec/docs/data-model.md#user-interfaces) defines
them. It builds on the `jar` analyzer, runs after `spring` if that runs,
and reads the documents inside the JAR through
[`sdmap_java_archive`](../../libs/java_archive/) and
[`sdmap_html`](../../libs/html/). HTML is only parsed; nothing in it is
executed or loaded.

| Plugin | Type | Does |
|---|---|---|
| `SdmapHtmlAnalyzer.Analyzer` | analyzer `html` (requires `jar`, runs after `spring`) | Screens, areas and UI elements of each document, the interactions that links, forms and buttons offer and the requests they send, embedded code and diagnostics; hosts the dialects of HTML |

It applies when the map has an HTML file of an artifact (a `template` or
`resource_file` with the media type `text/html`, which `spring` records).

What it finds:

| Element or link | From |
|---|---|
| `screen` (`ui.kind` `page`), `represents` its `template` or `resource_file` | each `.html` or `.htm` file below the classpath root, and the web files of a WAR, except fragment documents; label from `<title>` |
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
options. Dialects read other files of the artifact, such as a message
bundle, only through the document's `read` function.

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
| `exclude` | `["**/webjars/**"]` | Glob patterns of document keys (paths below the classpath root) to leave out, such as third-party resources; `*` within a segment, `**` any number of segments, `?` one character |
| `max_entries`, `max_entry_size`, `max_total_size`, `max_ratio` | see `SdmapJavaArchive.Zip` | Limits for reading the JAR |

## License

[AGPL-3.0-only](LICENSES/AGPL-3.0-only.txt)
