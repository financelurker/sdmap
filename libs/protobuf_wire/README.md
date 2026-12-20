<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Protocol Buffers wire reader (`sdmap_protobuf_wire`)

A bounded reader of the Protocol Buffers wire format, shared by the
Software Documentation Map plugins. `SdmapProtobufWire.decode/2` reads the
fields of one message; `SdmapProtobufWire.FileDescriptor.decode/2` reads a
serialized `FileDescriptorProto`, as protoc embeds it in generated code
(the `grpc_java` plugin reads it from the outer `…Proto` class), with the
file's messages, enums and services.

The input is untrusted: the reader never raises, and limits the size of
its input, the number of fields and the nesting of message types.

## License

[AGPL-3.0-only](LICENSES/AGPL-3.0-only.txt)
