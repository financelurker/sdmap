<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: CC-BY-4.0
-->

# Technologies

A technology implements one or more [interaction concepts](../data-model.md#interaction-concepts-and-contracts).
Each technology defines, for the contracts it implements:

- its **namespace**: where an address is valid;
- its **canonical address**: one spelling for one contract, whatever
  language or framework the code is written in, so that equal contracts
  get equal [contract ids](../data-model.md#contract-elements);
- the members of its **attribute**, named after the technology.

A technology MAY also define **patterns**: addresses that stand for many
concrete ones, and when two of them
[match](../data-model.md#matching-contracts).

| Technology | Concepts | Contract types |
|---|---|---|
| [`http`](http.md) | `call` | `operation` |
| [`grpc`](grpc.md) | `call` | `operation` |
| [`java`](java.md) | `call` | `operation` |
| [`beam`](beam.md) | `call` | `operation` |
| [`cli`](cli.md) | `call` | `operation` |
| [`kafka`](kafka.md) | `message` | `channel` |
| [`amqp`](amqp.md) | `message` | `channel` |
| [`jms`](jms.md) | `message` | `channel` |
| [`spring_event`](spring_event.md) | `message` | `channel` |
| [`queue`](queue.md) | `message` | `channel` |
| [`reactor`](reactor.md) | `message` | `channel` |
| [`sql`](sql.md) | `data`, `call` | `dataset`, `operation` |
| [`neo4j`](neo4j.md) | `data`, `call` | `dataset`, `operation` |
| [`schedule`](schedule.md) | `trigger` | `trigger` |
| [`startup`](startup.md) | `trigger` | `trigger` |
| [`env`](env.md) | `configuration` | `config_source` |
| [`jvm_property`](jvm_property.md) | `configuration` | `config_source` |
| [`argument`](argument.md) | `configuration` | `config_source` |
| [`file`](file.md) | `configuration`, `data`, `trigger` | `config_source`, `dataset`, `trigger` |
| [`web`](web.md) | `interaction` | `interaction` |

Technology names match `^[a-z][a-z0-9_-]{0,63}$`. A plugin MAY use a
technology that this specification does not define; its name then starts
with `x-` and the name of its vendor or plugin, such as `x-acme-bus`.
Technologies that maps of different vendors share belong in this
specification.
