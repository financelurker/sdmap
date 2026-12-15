// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package com.example.orders.api;

/** Stands in for the message class protoc generates; only what the gRPC code uses. */
public final class PlaceOrderRequest implements com.google.protobuf.Message, PlaceOrderRequestOrBuilder {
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

    public static Builder newBuilder() {
        return new Builder();
    }

    @Override
    public String getItem() {
        return item;
    }

    /** Stands in for the builder protoc generates. */
    public static final class Builder implements PlaceOrderRequestOrBuilder {
        private String item = "";

        private Builder() {}

        public Builder setItem(String value) {
            this.item = value;
            return this;
        }

        public Builder addTags(String value) {
            return this;
        }

        public Builder putQuantities(String key, int value) {
            return this;
        }

        @Override
        public String getItem() {
            return item;
        }

        public PlaceOrderRequest build() {
            return new PlaceOrderRequest(item);
        }
    }
}
