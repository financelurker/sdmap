// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package com.example.orders.api;

/** Stands in for the message class protoc generates; only what the gRPC code uses. */
public final class PlaceOrderReply implements com.google.protobuf.Message {
    private static final PlaceOrderReply DEFAULT = new PlaceOrderReply("");

    private final String id;

    private PlaceOrderReply(String id) {
        this.id = id;
    }

    public static PlaceOrderReply getDefaultInstance() {
        return DEFAULT;
    }

    public static PlaceOrderReply of(String id) {
        return new PlaceOrderReply(id);
    }

    public String getId() {
        return id;
    }
}
