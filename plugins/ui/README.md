<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# UI plugin (`sdm_ui`)

Builds the flow of user interfaces, the same way for every technology, as
the specification's [User interfaces](../../spec/docs/data-model.md#user-interfaces)
and [UI flow](../../spec/docs/data-model.md#ui-flow) define it. Analyzers
of a technology, such as [`html`](../html/), deliver what a human can
operate and where; this analyzer runs after them and reads only the map.

| Plugin | Type | Does |
|---|---|---|
| `SdmUi.Analyzer` | analyzer `ui` (runs after `html`, `js` and `spring`) | `leads_to` links and the `outcomes` of interactions, `unserved_request` diagnostics |

It applies when the map has an `interaction`. It has no options.

What it adds:

| What | From |
|---|---|
| `leads_to` (interaction → screen or area), outcome `unspecified`, `heuristic: true` | the elements that `offers` the interaction → their `requests` → the code that `exposes` the operation (same contract id, or overlapping address patterns) → the templates it `renders` → the screens and areas that `represents` them |
| `outcomes` `[{"name": "unspecified", "heuristic": true}]` of an interaction | an interaction without outcomes that has such a next state |
| `unserved_request` diagnostic, at the nearest screen or area | a request to an operation of the application that no code of the map serves, while code serves other operations of its technology and namespace |

Not here: which outcome is a success and which an error (it needs the
code's return values and redirects), and addresses that an earlier
analyzer could not resolve, which stay open.

## License

[AGPL-3.0-only](LICENSES/AGPL-3.0-only.txt)
