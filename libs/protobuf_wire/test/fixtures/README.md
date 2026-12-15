<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Test descriptors

`shop.pb` and `legacy.pb` are the serialized `FileDescriptorProto`s of
`shop.proto` and `legacy.proto`, as protoc writes them (protoc of
grpcio-tools 1.86.1): the only file of

    protoc -I. --descriptor_set_out=shop.set shop.proto

without the `FileDescriptorSet` around it (its first field: tag `0x0a`,
then a varint length). They are committed so that the tests need no
protoc.
