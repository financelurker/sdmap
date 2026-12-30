<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: CC-BY-4.0
-->

# Technology `queue`

Queues in the memory of a running program over which its threads hand
objects to each other, such as a `BlockingQueue` of Java: one thread puts an
object in, another one takes it out and works with it. Concept: `message`;
contract type: `channel`.

**Namespace:** the application, by the same rules as for
[`sql`](sql.md): a queue leaves no running application.

**Address:** the field that holds the queue, as its class and name joined
by `#`, such as `com.example.OrderController#waiting` (nested classes with
`$`). Where several fields hold the same queue, it is the one nearest to
where the queue is made; without one, it is the class and the method that make
it. The queues of all objects of a class are one channel.

**Delivery:** the code that puts an object in `publishes`, the code that
works with what it takes `listens`: a method that only takes an object and
returns it stands for its callers. Publishing is asynchronous. Each object
goes to one of those that take from the queue; if several methods do, their
`listens` links have `heuristic: true`. A `publishes` link has
`runs: possible` where the code puts the object into one of several queues.

A thread often does something else before it waits for the first object.
`calls` and `uses` of its `listens` link then name what may run after it took one (see
[link attributes](../data-model.md#links)).

**No channel** is a queue that hands nothing over: one that a single method
fills and empties, or a pool, whose objects are taken and put back.

There is no attribute of its own.
