// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.grpc.greeter;

/** Stands in for the message class protoc generates; only what the gRPC code uses. */
public final class HelloReply implements com.google.protobuf.Message {
    private static final HelloReply DEFAULT = new HelloReply("");

    private final String message;

    private HelloReply(String message) {
        this.message = message;
    }

    public static HelloReply getDefaultInstance() {
        return DEFAULT;
    }

    public static HelloReply of(String message) {
        return new HelloReply(message);
    }

    public String getMessage() {
        return message;
    }
}
