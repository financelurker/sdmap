<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: CC-BY-4.0
-->

# Technology `kafka`

Apache Kafka topics. Concept: `message`; contract type: `channel`.

**Namespace:** the Kafka cluster, or `null` if it is not known.

**Address:** the topic name as written in the code. A `${…}`
placeholder stays as written; patterns that name no fixed channel have no contract.

**Attribute `kafka`:** `topic`, the topic name as written.
