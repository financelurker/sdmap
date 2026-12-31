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
(`setup amqp`) holds the templates and listener container factories
that the code builds, each a `component` with `setup.kind`:

| Kind | What | `setup` members besides `kind` |
|---|---|---|
| `template` | A template that sends, such as a Spring `RabbitTemplate` bean | `name` (such as its bean name), `class` (its class) |
| `listener_factory` | A factory of the containers that run listeners, such as a Spring `SimpleRabbitListenerContainerFactory` | `name` (such as its bean name), `class` (its class) |
| `event_externalizer` | The framework where it sends an event of the application to an exchange, such as Spring Modulith for a class with `@Externalized`: a `listens` link leads from it to the channel of the event; the queues bound to an exchange are not part of the map | `class` (the class of the event) |
| `interceptor` | Code that runs before each message is sent or handed to a listener, such as a Spring AMQP `MessagePostProcessor` before publish or after receive | `side` (`producer` or `consumer`) |

A producer interceptor links with `intercepts` to the templates that
register it, and a `publishes` link names the templates its sends go
through in `clients`. A consumer interceptor links with `intercepts` to
each listener method that the factory registering it runs. As in
[`kafka`](kafka.md), both have `phase: before`,
`mechanism: pipeline`, `stage: transport`, `order` as registered and
`binding: registration`.
