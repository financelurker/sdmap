<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Changelog

All notable changes to `sdmap_protobuf_wire` are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- A field of a message says of what `kind` its type is: `scalar`,
  `message` or `enum`.
- `SdmapProtobufWire.decode/2`: the fields of one message in the Protocol
  Buffers wire format, with a limit on their number.
- `SdmapProtobufWire.FileDescriptor.decode/2`: the name, package, syntax,
  Java options, messages (with map fields resolved), enums and services
  of a serialized `FileDescriptorProto`, with limits on size, depth and
  fields.

### Changed

- Renamed the Mix application `sdm_protobuf_wire` to `sdmap_protobuf_wire` and its modules from
  `SdmProtobufWire` to `SdmapProtobufWire`.
