<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Lifecycle library (`sdmap_lifecycle`)

What the entries of an application do to its stored data: which request,
message or schedule creates, reads, updates or deletes the records of a
dataset, from which value to which it takes a field such as a status, and
which value it needs before. The core runs it once for a map and stores the
result there, as "What entries do to stored data" of the specification
says, so every output and query reads the same.

`SdmapLifecycle.evaluated/5` takes the elements and links of a map and what its
calls run (`SdmapReach.CallTargets.find/2`), and evaluates the functions, those that
do not depend on each other at the same time. `SdmapLifecycle.usage/4` returns the
elements and links with `usage` on the datasets and `runs_after` on the links of the
entries.

## How it works

Every function that an entry leads to is walked once, after the functions
that it calls. The walk keeps the values that a field may have on the way to
each step, as a table: which value before leads to which now. The result
is a summary of the function in terms of what its caller hands over, which
each call then puts together with what the caller knows.

Where that is not possible, the results say less instead of something wrong:

| In the code | The results tell |
|---|---|
| A condition that the map does not have as data | both ways |
| A loop, or code whose exceptions a `catch` handles and goes on | which values this part asks for and sets, not which leads to which; what comes before and after stays exact |
| A recursion, a call that may run several functions, or one on an object that the map does not know | which values are asked for and set, not which leads to which |
| A value that is set on an object that the map does not know | that any object with this field may have it, and any record of it, as the object may be stored later: the map does not tell where no framework does that, such as Spring Data JDBC |
| An access without `operations` | that the entry writes, not what |
| More than 32 values of a field, or 32 fields in one function | the same, with the reason `size`; what surely reads or writes stays sure |
| More than 64 fields whose values one function asks for or sets | the first 64; the fields left out have `more` |
| An object that a function gets and saves before it accesses the same table again | that it is saved, and any record of the table may then have its values |
| A handler that writes and then throws on | what comes before the exception stays sure; the write of the handler has the reason `rejected` |

## In words

`SdmapLifecycle.Report.sections/2` turns `usage` and `runs_after` into the
sections that `sdmap query impact`, the web map and the Mermaid output show:
`accesses` and `values of <field>` for a dataset, `runs after` for an entry.
More than 5 lines of a dataset that differ only in the entry are one line
with these entries below it. The map keeps each entry for itself.

## Growth

The work grows with the code that the entries lead to and with its calls. A
test counts the function calls for programs of one and of two times the size.

## License

[AGPL-3.0-only](LICENSES/AGPL-3.0-only.txt)
