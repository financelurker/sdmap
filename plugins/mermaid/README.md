<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Mermaid output (`sdm_mermaid`)

Output `mermaid`: writes the UML diagrams of the map (built by
[`sdm_uml`](../../libs/uml)) as [Mermaid](https://mermaid.js.org) text, the
same diagrams the web map shows.

```json
{"type": "mermaid", "path": "docs/uml", "max_visibility": "public"}
```

## Files

| Path | Content |
|---|---|
| `README.md` | Every diagram in a ```` ```mermaid ```` block under a heading that names where it sits, in depth-first order; GitHub and GitLab draw the blocks when they show the file |
| `diagrams/<name>-<id>.mmd` | Each diagram on its own, for Mermaid tools and for embedding elsewhere |

`<name>` is the diagram's name reduced to ASCII letters, digits and dashes;
`<id>` is derived from the diagram's node, so file names stay unique and the
same from build to build.

Class diagrams are Mermaid `classDiagram`s. Mermaid has no component or
package diagrams, so the component diagram of an artifact and the package
diagram of its code are `flowchart`s with subgraphs, and the text says so in
a comment. The interfaces of a component are circles linked to the node that
holds their content, labelled "provides …" (the HTTP API) or "requires …"
(the database and the configuration).

## Untrusted names

Names come from the analyzed software. Inside the Mermaid text they are
written as entity codes, so no name can end a label, start a directive or
add a `click` handler. In the Markdown headings every character that means
something to Markdown or HTML is escaped. As with every output, the map is
filtered to the output's `max_visibility` first. The output has no options.

## License

[AGPL-3.0-only](LICENSES/AGPL-3.0-only.txt). A commercial license is available
from the copyright holder.
