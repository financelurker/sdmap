<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: CC-BY-4.0
-->

# SDMap specification 0.1.0

Status: **draft, unreleased**. Version 0.1.0 is completed by the first
technical slice (a Java artifact rendered as a web map) and may still change
until it is released.

The specification defines three documents, each with a JSON Schema in
[`priv/schemas/`](../priv/schemas/) and an example in
[`examples/`](../examples/):

| Document | Schema | Text |
|---|---|---|
| Map: the elements of an artifact or release and their links | `map.schema.json` | [Data model](data-model.md) |
| Snapshot manifest: what each source delivered, and from where | `snapshot.schema.json` | [Snapshots](snapshots.md) |
| Project configuration | `config.schema.json` | [Configuration](configuration.md) |
| User configuration: the projects an implementation knows and their folders | `user_config.schema.json` | [Configuration](configuration.md#user-configuration) |

How one map refers to another, and how it may bundle what it needs from
it, is described in [References between maps](map-references.md). The
[technologies](technologies/README.md) define how contracts of HTTP,
gRPC, messaging, SQL, graph databases, schedules and web user interfaces
are addressed.

All three are written in the [canonical JSON encoding](encoding-and-ids.md),
and every identifier is derived from content as described there.

The key words "MUST", "MUST NOT", "SHOULD" and "MAY" are to be interpreted as
described in RFC 2119.

## Versioning

The specification follows Semantic Versioning. Each document states the
version it follows (`spec_version`, `snapshot_version`, `config_version`).
While the major version is 0, a minor version may break compatibility; from
1.0.0 on, breaking changes need a new major version and a migration path.

## Not yet specified

Views and roles, and the vocabulary of
further element and link types. They are added when SDMap first needs them.
