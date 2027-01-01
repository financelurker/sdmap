<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# UML library (`sdmap_uml`)

UML diagrams of a Software Documentation Map, shared by the outputs that
show them: the web map and the Mermaid output. It is a library, not a
plugin: it has no connector, analyzer or output of its own.

| Module | Does |
|---|---|
| `SdmapUml.View` | Projects the map onto a view: the layers it selects, and, for the abstractions it selects, components (such as Spring beans) in place of the classes they represent, with the links of those classes moved to them; along a chain of representers the highest selected one wins |
| `SdmapUml.Build` | Turns a map's elements and links into nested diagrams: a component per artifact with its HTTP API, components framed by stereotype (Web, Services, Persistence, Setup, Components; the components of an OTP release that represent modules with a behaviour in a frame per stereotype, such as Analyzers), code, database, configuration, templates, jobs, files and libraries; a package diagram of the code; a class diagram per package |
| `SdmapUml.Node`, `SdmapUml.Member`, `SdmapUml.Edge`, `SdmapUml.Use` | The diagram model: boxes that nest, their attributes and operations, and the relationships between siblings; plain getters and setters are no operations but `{get}`/`{set}` on their field; the behaviours of a bean with the contracts each uses, also deeper in its flow |
| `SdmapUml.Layout` | Lays out the nested diagrams in integer units: each inner diagram drawn at 1/4 of the size of the box around it, boxes in layers with edges routed around them (a package diagram of more than 40 packages as a nearly square grid by dependency layer, its edges kept as relations of each box instead of routed), text measured in monospace columns and shortened with "…" where it does not fit; a bean gets its state compartment and a box for each behaviour (a method that offers an entry, or a public operation), one below the other, in which viewers draw the flow, and beside it the contracts its behaviours use: left what starts them and what they read, right their effects, each with a port on the behaviours that use it |
| `SdmapUml.Layout.Arranged` | Where the boxes, lines and labels of a diagram lie, by their sizes and what the lines join: the same diagram is arranged once, also over several renderings |
| `SdmapUml.Layout.Box`, `SdmapUml.Layout.Line`, `SdmapUml.Layout.Path` | The laid-out boxes, lines of text and edges that outputs draw |
| `SdmapUml.Effects` | What runs with the methods of a map without a call of theirs (callbacks, what intercepts their steps), for `SdmapReach.Effects` |
| `SdmapUml.Requests` | Which call in a method's control flow makes each of its requests and publications (a gRPC stub call exactly, otherwise the client library call on a line of the link's `lines`, with its fluent chain), and which code handles them, so that diagrams show the call at its place and follow it to its handler |
| `SdmapUml.Mermaid` | Writes each diagram as Mermaid text: `classDiagram` for classes and tables, `flowchart` as an approximation of component and package diagrams |
| `SdmapUml.Ui` | The user interfaces of a map, grouped by the folder of their screens: each group's flow (screens and shared areas as states, the interactions offered on them as transitions, a shared area once), the structure and diagnostics of its screens, and its interactions with their requests, the code serving them and their outcomes; the flow as a Mermaid `stateDiagram-v2` |

The diagrams come from element types, stereotypes and links, not from
knowledge of a framework: framework analyzers add stereotypes and roles
to elements (such as Spring's `controller` or `handler`), and the diagrams
show them.

Everything is deterministic: the same map gives the same diagrams and the
same text, whatever the order of its elements and links. Names from the
analyzed software are untrusted; the Mermaid text writes them as entity
codes so that no name can change the diagram's structure or add
directives, links or scripts.

The golden file [`test/golden/sample-app.md`](test/golden/sample-app.md)
shows every diagram of the JAR plugin's sample app, and GitHub renders them.

The tests check the drawing rules of the layout for the sample app and
for random maps (long and hostile names, wide characters, cycles, many
boxes): siblings do not overlap, children and text stay inside their box,
edges start and end at the borders of their boxes and cross no other box,
labels lie on no box, and beside their line, off other lines and labels where
there is room; all coordinates are integers.

## License

[AGPL-3.0-only](LICENSES/AGPL-3.0-only.txt)
