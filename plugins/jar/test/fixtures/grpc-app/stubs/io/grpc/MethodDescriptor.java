// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.grpc;

/** Placeholder with the real names that generated code uses. */
public final class MethodDescriptor<ReqT, RespT> {
    /** The kinds of calls. */
    public enum MethodType {
        UNARY,
        CLIENT_STREAMING,
        SERVER_STREAMING,
        BIDI_STREAMING,
        UNKNOWN
    }

    /** A marshaller. */
    public interface Marshaller<T> {}

    public static String generateFullMethodName(String fullServiceName, String methodName) {
        return fullServiceName + "/" + methodName;
    }

    public static <ReqT, RespT> Builder<ReqT, RespT> newBuilder() {
        return new Builder<>();
    }

    /** The builder. */
    public static final class Builder<ReqT, RespT> {
        public Builder<ReqT, RespT> setType(MethodType type) {
            return this;
        }

        public Builder<ReqT, RespT> setFullMethodName(String fullMethodName) {
            return this;
        }

        public Builder<ReqT, RespT> setSampledToLocalTracing(boolean value) {
            return this;
        }

        public Builder<ReqT, RespT> setRequestMarshaller(Marshaller<ReqT> marshaller) {
            return this;
        }

        public Builder<ReqT, RespT> setResponseMarshaller(Marshaller<RespT> marshaller) {
            return this;
        }

        public Builder<ReqT, RespT> setSchemaDescriptor(Object schemaDescriptor) {
            return this;
        }

        public MethodDescriptor<ReqT, RespT> build() {
            return new MethodDescriptor<>();
        }
    }
}
