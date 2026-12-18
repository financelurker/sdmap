<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: CC-BY-4.0
-->

# Technology `web`

A user interface in a web browser, rendered by a server (such as HTML
templates) or in the browser. Concept: `interaction`; contract type:
`interaction` (see [User interfaces](../data-model.md#user-interfaces)).

**Namespace:** the application that offers the interaction, as for a
`config_source` (for Spring, `spring.application.name`), or `null` if it
is not known.

**Address:** the request that the interaction sends, as the canonical
address of an [`http`](http.md) operation: route and action, such as
`POST /owners/{}/edit` for a form that saves an owner, or `GET /owners/{}`
for a link that shows one. Forms, links and buttons that send the same
request offer the same interaction. A form without an action sends its
request to the address of the page it is on; that address is resolved
from the route that renders the page, or the interaction is left out and
an `unresolved_address` diagnostic reported.

The UI element that sends the request also `requests` the `http`
operation, so that a chain goes on to the code that serves it.

Interactions that send no request, such as those handled only by scripts
in the browser, have no address in this version; their analyzers report
a `script_not_analyzed` diagnostic instead.

**Attribute `web`:** none in this version.
