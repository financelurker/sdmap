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
a placeholder that cannot be resolved stays as written. Patterns that
name no fixed channel have no contract.

**Attribute `kafka`:** `topic`, the topic name of the address.

**Setup.** The [setup](../data-model.md#setup) of the technology `kafka`
(`setup kafka`) holds the templates and listener container factories
that the code builds, each a `component` with `setup.kind`:

| Kind | What | `setup` members besides `kind` |
|---|---|---|
| `template` | A template that sends, such as a Spring `KafkaTemplate` bean | `name` (such as its bean name), `class` (its class) |
| `listener_factory` | A factory of the containers that run listeners, such as a Spring `ConcurrentKafkaListenerContainerFactory` | `name`, `class` |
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
