// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package com.example.orders.api;

/** Stands in for the message class protoc generates; only what the gRPC code uses. */
public final class PlaceOrderRequest implements com.google.protobuf.Message {
    private static final PlaceOrderRequest DEFAULT = new PlaceOrderRequest("");

    private final String item;

    private PlaceOrderRequest(String item) {
        this.item = item;
    }

    public static PlaceOrderRequest getDefaultInstance() {
        return DEFAULT;
    }

    public static PlaceOrderRequest of(String item) {
        return new PlaceOrderRequest(item);
    }

    public String getItem() {
        return item;
    }
}
