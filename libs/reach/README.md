<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Reach library (`sdmap_reach`)

Where a chain of a Software Documentation Map goes on from a contract, as
steps 3 and 5 of the specification's "Following a chain" say, and which
methods a dispatched call may run (step 1 and "Narrowing a dispatched
call"), shared by every reader that follows a call to the code handling
it: the core's query and the outputs (such as the web map's activity
diagrams).

| Function | Does |
|---|---|
| `SdmapReach.from/2` | Whether the chain ends at a contract, and the contracts whose code it goes on to |
| `SdmapReach.to/2` | The contracts from which a chain goes on to a contract |
| `SdmapReach.offerers/2` | The code that offers a contract (`exposes`, `listens`, `handles`), each with its link and whether it is only possible |
| `SdmapReach.access/2` | How to read a map given as lists of elements and links |
| `SdmapReach.homes/2` | The applications that share code: an artifact that several of them contain has a link to the contract of each (rule 9) |
| `SdmapReach.home/2`, `SdmapReach.behind/4` | The application a chain is in at an element, and at the code behind a contract |
| `SdmapReach.own/3` | The steps of code that a chain in an application follows: of the links to the contract of each application, the one to its own |
| `SdmapReach.others/2` | The applications a chain backwards is not in if code uses a contract |
| `SdmapReach.CallTargets.find/2` | What all dispatched calls of a map run, found once: the core keeps it with the map and hands it to the queries and outputs |
| `SdmapReach.CallTargets.object/2` | On which object a method calls another, of which classes, and with `SdmapReach.Passing.through/4` which interceptors that call passes |
| `SdmapReach.Dispatch.targets/5` | For a dispatched call in a method's code: each class the object may be of, with the method that runs for it |
| `SdmapReach.Dispatch.implementations/2` | The methods with code that override or implement each method |
| `SdmapReach.Dispatch.reached/2` | For each dispatched call of a method, the methods that the places making it reach together |
| `SdmapReach.Dispatch.followed/4` | The methods to follow for a `calls` link, given that |
| `SdmapReach.CallTargets.steps/4` | What each method leads to by its calls and the code that intercepts these, where calls that may run the same methods share one step |
| `SdmapReach.Interceptions.places/2` | What sets off the code that intercepts places (rules 7 and 8, backwards), by the place |
| `SdmapReach.Chains.new/4` | The steps of all chains of a map, for searches backwards: calls, and from code that sends to a contract to the code that receives it |
| `SdmapReach.Origins.find/3` | The entries that set off a method, nearest first, each with its chain |
| `SdmapReach.Origins.leading/2` | All that a graph leads to from some nodes |
| `SdmapReach.Order.in_order/3` | The steps out of a method (its calls and what it uses) in the order of its code, as "The order within a method" says |
| `SdmapReach.Order.calls_to/2` | The places in a method's code that call a method |
| `SdmapReach.Order.last_calls/1` | The last call of each source line |
| `SdmapReach.Order.calls/1` | These places for every method that a flow names |
| `SdmapReach.Effects.leaving/3` | The links by which code leaves the application, each with the methods that do so |
| `SdmapReach.Effects.reached/4` | What each method causes outside the application, itself and by all it runs, however far away |
| `SdmapReach.Effects.numbered/1` | The places of effects that are any terms, as `reached/4` takes them |
| `SdmapReach.Effects.elsewhere/3` | Which of these effects a chain in an application that shares code does not have |
| `SdmapReach.Places` | Sets of places in a list, such as the effects of a method, that take little room and join fast |
| `SdmapReach.CalleesFirst.order/2` | The nodes of a graph, each after all that it leads to, and those that lead to each other together |
| `SdmapReach.Dominators.tree/2` | Which nodes of a graph lie on every way to a node |
| `SdmapReach.Order.places/1` | The first place of each method that a flow names |
| `SdmapReach.Blocks.read/2` | The nested blocks of a method's code that lead to some of its steps: branches, loops, `try` with its handlers, and where a way ends |
| `SdmapReach.Condition` | Under which decisions a step runs, joined and negated |
| `SdmapReach.Words.text/2` | Such a condition in words |
| `SdmapReach.Concurrent.arrange/2` | The steps of a method, those that run in parallel as parts beside each other, and where it waits |

Readers pass how they read the map (`t:SdmapReach.access/0`), so the same
rules hold for an index, a streamed graph and plain lists. Results are
sorted by stable keys and do not depend on the order of the input.

## License

[AGPL-3.0-only](LICENSES/AGPL-3.0-only.txt)
