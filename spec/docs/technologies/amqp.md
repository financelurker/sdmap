<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: CC-BY-4.0
-->

# Technology `amqp`

AMQP queues, such as RabbitMQ queues. Concept: `message`; contract type: `channel`.

**Namespace:** the broker, or `null` if it is not known.

**Address:** the queue name as written in the code. A `${…}`
placeholder stays as written; patterns that name no fixed channel have no contract.

**Attribute `amqp`:** `queue`, the queue name as written.

A send links with `publishes` to the queue it reaches. Through the
default exchange, the routing key is the queue's name; a send to
another exchange reaches queues only through that exchange's bindings.

**Setup.** The [setup](../data-model.md#setup) of the technology `amqp`
(`setup amqp`) holds the listener container factories that the code
builds, each a `component` with `setup.kind`:

| Kind | What | `setup` members besides `kind` |
|---|---|---|
| `listener_factory` | A factory of the containers that run listeners, such as a Spring `SimpleRabbitListenerContainerFactory` | `name` (such as its bean name), `class` (its class) |
| `interceptor` | Code that runs before each message is handed to a listener, such as a Spring AMQP `MessagePostProcessor` after receive | `side: "consumer"` |

An interceptor links with `intercepts` to each listener method that the
factory registering it runs, as in [`kafka`](kafka.md): `phase: before`,
`mechanism: pipeline`, `stage: transport`, `order` as registered and
`binding: registration`.
