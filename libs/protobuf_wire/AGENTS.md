<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Agent notes: Protocol Buffers wire reader (`sdmap_protobuf_wire`)

A bounded reader of the Protocol Buffers wire format, shared by the Software
Documentation Map plugins. `SdmapProtobufWire.decode/2` reads the fields of
one message; `SdmapProtobufWire.FileDescriptor.decode/2` reads a serialized
`FileDescriptorProto`, as protoc embeds it in generated code (the
`grpc_java` plugin reads it from the outer `…Proto` class), with the file's
messages, enums and services.

Details are in the [README](README.md), the rules for the whole repository
in the [root `AGENTS.md`](../../AGENTS.md).

- License: AGPL-3.0-only. Every source file carries the matching SPDX
  header.
- May depend on `spec`, `sdk` and other libraries, without cycles, declared
  with `sdmap_dep/2` in `mix.exs`.
- A user-visible change adds an entry under `## [Unreleased]` in
  `CHANGELOG.md`.

## Checking a change

```sh
mix format && mix compile --warnings-as-errors && mix credo --strict
mix dialyzer && mix test --warnings-as-errors
```

Projects that use this one can break too. List and check them all from
`tools/`:

```sh
mix sdmap.affected --run
```
