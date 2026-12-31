<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# UI plugin (`sdmap_ui`)

Builds the flow of user interfaces, the same way for every technology, as
the specification's [User interfaces](../../spec/docs/data-model.md#user-interfaces)
and [UI flow](../../spec/docs/data-model.md#ui-flow) define it. Analyzers
of a technology, such as [`html`](../html/), deliver what a human can
operate and where; this analyzer runs after them and reads only the map.

| Plugin | Type | Does |
|---|---|---|
| `SdmapUi.Analyzer` | analyzer `ui` (runs after `html`, `js` and `spring`) | `leads_to` links and the `outcomes` of interactions, `unserved_request` diagnostics |

It applies when the map has an `interaction`. It has no options.

What it adds:

| What | From |
|---|---|
| `leads_to` (interaction → screen or area) with outcomes `ok` or `error`, `heuristic: true` where the outcome is a guess | the elements that `offers` the interaction → their `requests` → the code that `exposes` the operation (same contract id, or overlapping address patterns) → its views (`spring.views`): a view → the templates of its `view_name` → the screens and areas that `represents` them; a redirect or forward → what the code serving `GET` of its path shows on success (at most 3 deep) |
| `leads_to` with outcome `unspecified`, `heuristic: true` | as above, for code without views: the templates it `renders` |
| `outcomes` of an interaction, with validation feedback from the backend for an `error` that checks the binding | an interaction without outcomes that has such next states |
| `unserved_request` diagnostic, at the nearest screen or area | a request to an operation of the application that no code of the map serves, while code serves other operations of its technology and namespace |

Not here: addresses that an earlier analyzer could not resolve, which
stay open; dialects such as [`thymeleaf_spring`](../thymeleaf_spring/)
resolve them.

## License

[AGPL-3.0-only](LICENSES/AGPL-3.0-only.txt)
