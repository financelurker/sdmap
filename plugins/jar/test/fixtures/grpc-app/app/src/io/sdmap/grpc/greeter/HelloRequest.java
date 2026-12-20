// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.grpc.greeter;

/** Stands in for the message class protoc generates; only what the gRPC code uses. */
public final class HelloRequest implements com.google.protobuf.Message, HelloRequestOrBuilder {
    private static final HelloRequest DEFAULT = new HelloRequest("");

    private final String name;

    private HelloRequest(String name) {
        this.name = name;
    }

    public static HelloRequest getDefaultInstance() {
        return DEFAULT;
    }

    public static HelloRequest of(String name) {
        return new HelloRequest(name);
    }

    public static Builder newBuilder() {
        return new Builder();
    }

    @Override
    public String getName() {
        return name;
    }

    /** Stands in for the builder protoc generates. */
    public static final class Builder implements HelloRequestOrBuilder {
        private String name = "";

        private Builder() {}

        public Builder setName(String value) {
            this.name = value;
            return this;
        }

        @Override
        public String getName() {
            return name;
        }

        public HelloRequest build() {
            return new HelloRequest(name);
        }
    }
}
