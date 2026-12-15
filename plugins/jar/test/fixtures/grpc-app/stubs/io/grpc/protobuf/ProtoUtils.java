// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.grpc.protobuf;

import com.google.protobuf.Message;
import io.grpc.MethodDescriptor;

/** Placeholder with the real name. */
public final class ProtoUtils {
    public static <T extends Message> MethodDescriptor.Marshaller<T> marshaller(T defaultInstance) {
        return null;
    }
}
