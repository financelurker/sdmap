<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: CC-BY-4.0
-->

# Technology `spring_event`

Application events of the Spring Framework: objects that code publishes
through an `ApplicationEventPublisher` (or the `ApplicationContext`) and
that Spring hands to every listener of a matching type in the same
application context. Concept: `message`; contract type: `channel`.

**Namespace:** the application, by the same rules as for
[`sql`](sql.md): an event leaves no running application, so two
applications that publish the same event class do not reach each
other's listeners.

**Address:** the fully qualified name of the event class, such as
`com.example.OrderPlaced` (nested classes with `$`). An event that is not
an `ApplicationEvent` (a payload, which Spring wraps in a
`PayloadApplicationEvent`) has the address of its own class. A generic
event that Spring delivers by its type argument, such as the lifecycle
events of Spring Data, has the address of its class with the argument:
`org.springframework.data.relational.core.mapping.event.AfterSaveEvent<com.example.Order>`.

**Delivery:** Spring delivers an event to every listener whose event type
is the event's class or one of its super types. A listener therefore
`listens` on the channel of its own event type and on the channel of
every subtype of it that the map knows; a listener of a generic event
class without an argument also listens on the channels of the class with
an argument. As a payload reaches the listeners wrapped in a
`PayloadApplicationEvent`, a listener of `ApplicationEvent` also listens
on the channels of payloads, and so does a listener of
`PayloadApplicationEvent` without a payload class. By default a listener
runs in the thread of the publisher, before publishing returns: its
`listens` link has `synchronous: true` (see
[link attributes](../data-model.md#links)). A multicaster with an `ErrorHandler` that
throws nothing gives it `errors: contained`; an executor with one thread behind
`@Async` is its `lane`. A `@TransactionalEventListener` has a `phase`, and with
`fallback` what it does where the publisher has no transaction (`fallbackExecution`).

**Stored events:** Spring Modulith stores an event for each listener that
waits for the commit, until that has run. Code that asks for what is still
stored (`resubmitIncompletePublications`) `publishes` to the channel with the
address `org.springframework.modulith.events.IncompleteEventPublications`,
and each of these listeners `listens` on it with `runs: possible` and no
`phase`: which events are left is known only at run time. An event that Spring
Modulith sends to a broker has a component of the setup of that broker as
listener (see [`kafka`](kafka.md) and [`amqp`](amqp.md)).

**Own publishers and multicasters:** the application may implement
`ApplicationEventPublisher` or extend the multicaster. Where its code goes on
to Spring only sometimes, the `publishes` link of who calls such a publisher
has `runs: possible`, and so has the `listens` link of each listener behind
such a multicaster. The call itself is a `calls` link to the method of the
application. The same holds for any method that gets an event and publishes it
only sometimes, such as only if a publisher is set.

**Attribute `spring_event`:** `class`, the event class of the address.
