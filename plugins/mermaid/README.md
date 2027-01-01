<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Mermaid output (`sdmap_mermaid`)

Output `mermaid`: writes the UML diagrams of the map (built by
[`sdmap_uml`](../../libs/uml)) as [Mermaid](https://mermaid.js.org) text, the
same diagrams the web map shows.

```json
{"type": "mermaid", "path": "docs/uml"}
```

## Files

| Path | Content |
|---|---|
| `README.md` | Every diagram in a ```` ```mermaid ```` block under a heading that names where it sits, in depth-first order; GitHub and GitLab draw the blocks when they show the file. At its end, what the entries do to the records of each dataset, and what each entry runs after |
| `diagrams/<name>-<id>.mmd` | Each diagram on its own, for Mermaid tools and for embedding elsewhere |
| `across.json` | The sequence diagrams by the element they start at, and the contracts that the flow of each crosses, also deeper than it shows; `sdmap` reads it to link the diagrams of the user's maps (`<folder>.across.md`) |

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
the method makes, from class to class, in the blocks of its code: `opt` and
`alt` for branches, `loop` for loops, `critical` with an `option` for each
`catch`, and a note where a branch ends the method. A call stands at each
place that makes it; what a longer one does is drawn at the first, and a
note at the others says `as above`. The body of a lambda shows its calls in its
place. A call of a method that others override or implement is an `alt`
with a branch for each method that it can reach, as far as the map tells,
else for each implementation. A call back into a method that is already being followed is marked as
recursion. At most 500 calls and 50,000 characters (what Mermaid draws) per
diagram; a note says when more were left out. What a method reads, writes or requires is
a message to the table or setting, and a routine of a database that it calls goes on with
what that does. Below the last level, a note says `goes on, not shown`. A listener that waits for
the transaction stands where that ends; where none runs, a note says that it does not run.

Cross-cutting behaviour (`intercepts` links, such as servlet filters,
handler interceptors, transactions and aspects) stands at the calls it
intercepts, as in the web map. Code whose flow the map knows is a message before
the call or after it, from the outside in by stage, then order:
`«aspect» check()`, or `«callback» stamp() · on persist` for a callback of an
entity. Code that goes round the call has a `rect` with a note that names it.
Anything else, such as the transactions of a framework, is a note:
`also: Transactions (propagation requires_new)`. Where nothing says in which order
they run, a note says `order not known among 2`. A call within one class passes no
proxy, and a call that a framework runs asynchronously is an open arrow.

What a method starts in parallel (see
[Code that runs in parallel](../../spec/docs/data-model.md#code-that-runs-in-parallel))
is a `par` fragment: a part for each task (`in parallel`, or `in parallel,
several at once` where a loop starts them), with open arrows, and last what
the method does `meanwhile`. The fragment ends where the method waits for
its tasks, with a note such as `waits for price(), count()`. One task with
nothing beside it is only an open arrow.

## User interfaces

Last come the user interfaces of the map (screens, areas, UI elements and
interactions; see the spec's
[User interfaces](../../spec/docs/data-model.md#user-interfaces)), grouped
by the folder of the screens' keys (`templates/owners`), one section per
group under the heading `UI › <artifact> › <folder>`:

- The **flow** as a `stateDiagram-v2`: screens and areas are states, the
  interactions offered on them transitions, labelled with the element that
  offers them and, unless it is `unspecified`, the outcome. A shared area
  (such as the navigation of a layout) is one state with its own
  transitions, and each screen that includes it says `+ <area>`. Screens of
  other groups that a transition leads to say which group they are in. A
  state with diagnostics shows ⚠ and their number. An interaction whose
  next state is not known has no transition, and the text says how many
  there are; nothing is guessed. The flow is also a `.mmd` file.
- Each **screen and shared area**: its key and kind, the shared areas it
  includes, its structure in source order (areas and UI elements, with
  their labels, `conditional` and `repeated`, and the interaction each one
  offers or the operation it requests), and its diagnostics with code,
  detail, place and analyzer, marked ⚠.
- A table of the group's **interactions**: where each is offered, the
  operations it requests, the code that serves them (by the same contract,
  or "(possible)" by a `matches` link), and its outcomes with the screens
  they lead to.

The user interfaces are written once, not per view. A map without screens
has no such sections.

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
add a `click` handler. In the Markdown text (headings, the sections of user
interfaces and their tables) every character that means something to
Markdown or HTML is escaped.

## License

[AGPL-3.0-only](LICENSES/AGPL-3.0-only.txt). A commercial license is available
from the copyright holder.
