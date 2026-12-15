// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.grpc;

/** Placeholder with the real names that generated code uses. */
public final class ServerServiceDefinition {
    public static Builder builder(ServiceDescriptor serviceDescriptor) {
        return new Builder();
    }

    /** The builder. */
    public static final class Builder {
        public <ReqT, RespT> Builder addMethod(
                MethodDescriptor<ReqT, RespT> method, ServerCallHandler<ReqT, RespT> handler) {
            return this;
        }

        public ServerServiceDefinition build() {
            return new ServerServiceDefinition();
        }
    }
}
