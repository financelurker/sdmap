// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.shop.api;

/** Stands in for the message class protoc generates; only what the code here uses. */
public final class Basket implements com.google.protobuf.Message {
    private final String customer;
    private final java.util.List<String> items;

    private Basket(String customer, java.util.List<String> items) {
        this.customer = customer;
        this.items = items;
    }

    public static Basket getDefaultInstance() {
        return new Basket("", java.util.List.of());
    }

    public static Builder newBuilder() {
        return new Builder();
    }

    public String getCustomer() {
        return customer;
    }

    public java.util.List<String> getItemsList() {
        return items;
    }

    public static final class Builder {
        private String customer = "";
        private final java.util.List<String> items = new java.util.ArrayList<>();

        private Builder() {}

        public Builder setCustomer(String value) {
            this.customer = value;
            return this;
        }

        public Builder addItems(String value) {
            this.items.add(value);
            return this;
        }

        public Basket build() {
            return new Basket(customer, items);
        }
    }
}
