<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: CC-BY-4.0
-->

# Technology `kafka`

Apache Kafka topics. Concept: `message`; contract type: `channel`.

**Namespace:** the Kafka cluster, or `null` if it is not known: the host
names of its bootstrap servers, in lower case, without scheme, user info
and port, sorted and joined with commas (`kafka-2:9092,kafka-1:9092`
gives `kafka-1,kafka-2`). Lists with different host names count as
different clusters, even if they reach the same one.

**Address:** the topic name, after `${…}` placeholders are resolved by
the rules for [configuration values](../data-model.md#configuration-values);
a placeholder that cannot be resolved stays as written. A listener that
subscribes to a pattern has it as its address, in the syntax of
[address patterns](../data-model.md#matching-contracts): `*` for any text,
also none, and `?` for one character, so that the regular expression
`orders\..+` gives `orders.?*`. Of a regular expression, only its literal
text, `.`, `.*`, `.+`, an escaped character and `|` between whole topics can be
written so; others have no contract.

**Matching:** two channels of `kafka`
[match](../data-model.md#matching-contracts) by `pattern` if some topic name
matches both addresses, with `{}` for a value that the code computes (at
least one character). A topic with a placeholder that cannot be resolved
matches none (`SdmapSpec.Pattern.overlap/3`).

**Attribute `kafka`:** `topic`, the topic name or pattern of the address.

**Failures.** A listener that fails MAY send its record on to a dead letter
topic. That is a `publishes` of the listener with `runs: possible`, unless the listener
always fails, and `phase: after_throwing`, so that the
chain goes on to what listens there, such as a `@DltHandler` of Spring. Code that
runs because the listener failed, such as an error handler, links with
`intercepts` to the listener, with `phase: after_throwing`, `mechanism: pipeline`,
`binding: registration` and `stage: transport`. The topics in between, on which a
framework retries a record, are not part of the map.

**Setup.** The [setup](../data-model.md#setup) of the technology `kafka`
(`setup kafka`) holds the templates and listener container factories
that the code builds, each a `component` with `setup.kind`:

| Kind | What | `setup` members besides `kind` |
|---|---|---|
| `template` | A template that sends, such as a Spring `KafkaTemplate` bean | `name` (such as its bean name), `class` (its class) |
| `listener_factory` | A factory of the containers that run listeners, such as a Spring `ConcurrentKafkaListenerContainerFactory` | `name`, `class` |
| `event_externalizer` | The framework where it sends an event of the application to a topic, such as Spring Modulith for a class with `@Externalized`: a `listens` link leads from it to the channel of the event and a `publishes` link to the topic, if that is known | `class` (the class of the event) |
| `interceptor` | Code that runs before each record is sent or handed to a listener, such as a `ProducerInterceptor` or a Spring `RecordInterceptor` | `side` (`producer` or `consumer`) |

A producer interceptor links with `intercepts` to the templates it
applies to, and a `publishes` link names the templates its sends go
through in `clients`, so that a chain passes them (rule 7). A consumer
interceptor links with `intercepts` to each listener method that the
factory registering it runs. Both have `phase: before`, `mechanism:
pipeline`, `stage: transport` and `order` as registered; `binding:
global` marks one that applies to every template or listener of the
framework's own setup (such as a producer interceptor in the
configuration), `binding: registration` one that the code registers.
