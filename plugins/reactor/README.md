<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Reactor plugin (`sdmap_reactor`)

Finds the chains of operators that Java code writes with
[Project Reactor](https://projectreactor.io/)'s `Mono` and `Flux`, so that
outputs can say what happens to the elements without knowing Reactor. It
builds on what the `jar` analyzer found. Nothing is executed.

| Plugin | Type | Does |
|---|---|---|
| `SdmapReactor.Analyzer` | analyzer `reactor` (requires `jar`) | Marks each chain in the attribute `steps` of the method, and says what `Mono` and `Flux` hold in the attribute `containers` of the artifact |

It applies to code that calls a method of `Mono` or `Flux` or names one as a
type. Each chain is a
step `chain` of the layer `reactor` (see the
[data model](../../spec/docs/data-model.md#steps-of-a-control-flow)):

- What an operator does, such as `call_and_wait` for `flatMap` of a `Mono`
  and `call_and_wait_at_once` for that of a `Flux`, is in the table of
  `SdmapReactor.Operators`. An operator that it does not list is part of the
  chain without `does`.
- How the calls belong together, the arguments of each operator and the
  types of the elements come from the data flow of the code
  (`SdmapJavaArchive.Chains`).

It has no options. The streams of Java itself belong to the
[`jar`](../jar/) plugin.

## License

[AGPL-3.0-only](LICENSES/AGPL-3.0-only.txt)
