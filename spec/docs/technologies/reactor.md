<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: CC-BY-4.0
-->

# Technology `reactor`

Sinks of [Project Reactor](https://projectreactor.io) in the memory of a
running program: code puts an element into a `Sinks.Many` or `Sinks.One`, and the
functions of each `Flux` or `Mono` that was made from it work with the element.
Concept: `message`; contract type: `channel`.

```java
sink.asFlux().subscribe(this::pack);   // pack listens
sink.tryEmitNext(order);               // publishes
```

**Namespace:** the application, by the same rules as for
[`sql`](sql.md): a sink leaves no running application.

**Address:** the field that holds the sink, as its class and name joined
by `#`, such as `com.example.OrderController#sink`, by the same rules as for
[`queue`](queue.md).

**Delivery:** each element goes to every chain that something subscribed to,
unlike a `queue`, which gives an object to one of those that take. If a chain has one
function, and each element gets there, the method with its code `listens`.
Otherwise the method that builds the chain does, and `calls` and `uses` of its link
name what the chain runs (see [link attributes](../data-model.md#links)). The
link has `heuristic: true` if the code shows no one who subscribes, only a method
that gives the chain away, or if the sink is one of several.

A function runs in the thread that puts the element in, before that call returns:
the link has `synchronous: true`. It has not behind an operator that may hand
elements to another thread or keep them for a while, such as `publishOn` or
`delayElements`.

There is no attribute of its own.
