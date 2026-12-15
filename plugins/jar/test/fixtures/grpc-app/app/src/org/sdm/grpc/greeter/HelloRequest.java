// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.sdm.grpc.greeter;

/** Stands in for the message class protoc generates; only what the gRPC code uses. */
public final class HelloRequest implements com.google.protobuf.Message {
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

    public String getName() {
        return name;
    }
}
