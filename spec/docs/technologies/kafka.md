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
