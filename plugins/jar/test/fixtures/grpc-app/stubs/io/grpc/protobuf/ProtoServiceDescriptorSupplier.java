// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.grpc.protobuf;

/** Placeholder with the real name. */
public interface ProtoServiceDescriptorSupplier extends ProtoFileDescriptorSupplier {
    com.google.protobuf.Descriptors.ServiceDescriptor getServiceDescriptor();
}
