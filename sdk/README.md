<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: Apache-2.0
-->

# SDMap plugin SDK (`sdmap_sdk`)

Behaviours and helpers for writing Software Documentation Map plugins:
connectors, analyzers, outputs and views.

Status: version 0.1.0 of the behaviours, draft and unreleased.

| Behaviour | Plugin kind | Step |
|---|---|---|
| `SdmapSdk.Connector` | Reads a source and delivers items for the snapshot | acquire |
| `SdmapSdk.Analyzer` | Turns snapshot items and earlier findings into elements and links | build |
| `SdmapSdk.Dialect` | A hook inside the analyzer of its base language (such as Thymeleaf or htmx in `html`): reads a parsed document, and other files of its artifact through it, and returns offers, addresses, bindings, marks, fragments, includes and diagnostics | build |
| `SdmapSdk.Output` | Renders the map into files | build |

Helpers such as `SdmapSdk.Ui` (screens, areas, UI elements, interactions
and their links), `SdmapSdk.Setup` and `SdmapSdk.Grpc` build the parts that
the specification defines with fixed keys, so that every plugin arrives at
the same ids.

Analyzers, dialects and outputs are pure functions of their input: no
file system, network, clock or environment, and byte-identical results for equal input.
An analyzer may report how far it has got through `progress` in its input,
for a progress bar; its result must not depend on that call. It may keep what a step returned
for the next build with `keep`.
See the module documentation of `SdmapSdk` for details and versioning.

## License

[Apache-2.0](LICENSES/Apache-2.0.txt)
