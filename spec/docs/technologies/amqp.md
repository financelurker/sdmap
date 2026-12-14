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
