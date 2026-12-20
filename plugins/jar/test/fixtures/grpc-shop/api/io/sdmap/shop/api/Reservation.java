// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.shop.api;

/** Stands in for the message class protoc generates; only what the code here uses. */
public final class Reservation implements com.google.protobuf.Message {
    private final String id;

    private Reservation(String id) {
        this.id = id;
    }

    public static Reservation getDefaultInstance() {
        return new Reservation("");
    }

    public static Builder newBuilder() {
        return new Builder();
    }

    public String getId() {
        return id;
    }

    public static final class Builder {
        private String id;

        private Builder() {}

        public Builder setId(String v) {
            this.id = v;
            return this;
        }

        public Reservation build() {
            return new Reservation(id);
        }
    }
}
