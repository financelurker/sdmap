<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# UML library (`sdm_uml`)

UML diagrams of a Software Documentation Map, shared by the outputs that
show them: the web map and the Mermaid output. It is a library, not a
plugin: it has no connector, analyzer or output of its own.

| Module | Does |
|---|---|
| `SdmUml.Build` | Turns a map's elements and links into nested diagrams: a component per artifact with its HTTP API, code, database, configuration, templates, jobs, files and libraries; a package diagram of the code; a class diagram per package |
| `SdmUml.Node`, `SdmUml.Member`, `SdmUml.Edge` | The diagram model: boxes that nest, their attributes and operations, and the relationships between siblings |
| `SdmUml.Mermaid` | Writes each diagram as Mermaid text: `classDiagram` for classes and tables, `flowchart` as an approximation of component and package diagrams |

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

## License

[AGPL-3.0-only](LICENSES/AGPL-3.0-only.txt)
