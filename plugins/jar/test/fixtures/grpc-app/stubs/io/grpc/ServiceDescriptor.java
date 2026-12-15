// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.grpc;

/** Placeholder with the real names that generated code uses. */
public final class ServiceDescriptor {
    public static Builder newBuilder(String name) {
        return new Builder();
    }

    /** The builder. */
    public static final class Builder {
        public Builder setSchemaDescriptor(Object schemaDescriptor) {
            return this;
        }

        public Builder addMethod(MethodDescriptor<?, ?> method) {
            return this;
        }

        public ServiceDescriptor build() {
            return new ServiceDescriptor();
        }
    }
}
