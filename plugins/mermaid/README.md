<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Mermaid output (`sdm_mermaid`)

Output `mermaid`: writes the UML diagrams of the map (built by
[`sdm_uml`](../../libs/uml)) as [Mermaid](https://mermaid.js.org) text, the
same diagrams the web map shows.

```json
{"type": "mermaid", "path": "docs/uml"}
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
holds their content, labelled "provides …" (the HTTP API, the gRPC API) or "requires …"
(the database and the configuration).

## Views

The diagrams are drawn once per view of the map (see the spec's
[configuration](../../spec/docs/configuration.md#views)). By default a
Spring application has two: `code`, the classes as they are, and `spring`,
where each bean stands in place of its class, framed by its stereotype
(Web, gRPC, Services, Persistence, Setup, Components), with the calls,
injections and other links of its class drawn between the beans. With a
single view the files are as above; with several, each heading starts with
the view's name, and the files are `diagrams/<view>/<name>-<id>.mmd`.
Sequence diagrams are written once.

## Sequence diagrams

After the UML diagrams comes a `sequenceDiagram` for each entry point of the
map: each method that serves an HTTP endpoint or runs a scheduled job (in
general: the method of an `exposes` or `handles` link). It shows the calls
the method makes, from class to class, in the order of the code (the
`order` attribute of `calls` links); branches and loops are not shown, and
the text says so in a comment. The body of a lambda shows its calls in its
place. A call back into a method that is already being followed is marked as
recursion. At most 500 messages per diagram; a note says when more were
left out.

Cross-cutting behaviour (`intercepts` links, such as servlet filters,
handler interceptors, transactions and aspects) frames the calls it
intercepts: a `rect` with a note that names it, nested from the outside in
by stage, then order. Advice code is a message inside its frame, before the
call or after it, depending on its phase; a call within one class passes no
proxy, and a call that a framework runs asynchronously is an open arrow.

## Options

| Option | Meaning |
|---|---|
| `sequence_depth` | How many levels of calls the sequence diagrams show below the entry method: an integer from 1 to 20, default 1 |
| `views` | The names of the views to draw, in this order; default all views of the map. A name the map has no view of is an error |

```json
{"type": "mermaid", "path": "docs/uml", "options": {"sequence_depth": 3}}
```

## Untrusted names

Names come from the analyzed software. Inside the Mermaid text they are
written as entity codes, so no name can end a label, start a directive or
add a `click` handler. In the Markdown headings every character that means
something to Markdown or HTML is escaped.

## License

[AGPL-3.0-only](LICENSES/AGPL-3.0-only.txt). A commercial license is available
from the copyright holder.
