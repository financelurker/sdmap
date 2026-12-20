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

An interaction that sends no request and is handled by a script in the
browser has the address `script` and the name of the function that the
script calls, as written: a dotted path of names, such as
`script confirmDelete` for `onclick="confirmDelete(this.dataset.id)"`,
or `script owners.remove`. A function that a script of the page itself
declares has the key of the file that declares it in its address, after
`in`, such as `script confirmDelete in templates/owners/ownerDetails.html`:
two pages that declare functions of the same name offer two
interactions, while a function of a shared fragment, such as a layout,
is one interaction of that fragment's file. A function that no script of
the page declares, such as one of a shared script file, has the address
without a file. Calls of the same function are the same interaction,
from whatever element and event. What the function does is
not part of the address; an analyzer that does not read its body says so
in its documentation. Such an interaction `requests` nothing. Script code
that an analyzer cannot read is reported as a `script_not_analyzed`
diagnostic instead (see [Embedded code](../data-model.md#embedded-code)).

**Offers:** an `offers` link of a `web` interaction may say how the
element starts it, with the attributes `event` (the browser event, such
as `click`, `submit` or `change`), `target` (where the answer is shown,
as written, such as htmx's `hx-target="#visits"`) and `swap` (how it is
shown, such as htmx's `hx-swap="outerHTML"`), each a constant text of at
most 200 characters from the source. They are hints for readers; they do
not change the interaction.

**Attribute `web`:** none in this version.
