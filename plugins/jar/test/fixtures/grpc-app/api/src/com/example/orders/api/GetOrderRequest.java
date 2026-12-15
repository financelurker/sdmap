// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package com.example.orders.api;

/** Stands in for the message class protoc generates; only what the gRPC code uses. */
public final class GetOrderRequest implements com.google.protobuf.Message {
    private static final GetOrderRequest DEFAULT = new GetOrderRequest("");

    private final String id;

    private GetOrderRequest(String id) {
        this.id = id;
    }

    public static GetOrderRequest getDefaultInstance() {
        return DEFAULT;
    }

    public static GetOrderRequest of(String id) {
        return new GetOrderRequest(id);
    }

    public String getId() {
        return id;
    }
}
