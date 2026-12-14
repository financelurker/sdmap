<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: CC-BY-4.0
-->

# Technology `jms`

Java Message Service destinations (queues and topics). Concept: `message`; contract type: `channel`.

**Namespace:** the broker, or `null` if it is not known.

**Address:** the destination name as written in the code. A `${…}`
placeholder stays as written; patterns that name no fixed channel have no contract.

**Attribute `jms`:** `destination`, the destination name as written.
