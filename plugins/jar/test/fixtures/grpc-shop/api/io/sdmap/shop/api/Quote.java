// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.shop.api;

/** Stands in for the message class protoc generates; only what the code here uses. */
public final class Quote implements com.google.protobuf.Message {
    private final long totalCents;

    private Quote(long totalCents) {
        this.totalCents = totalCents;
    }

    public static Quote getDefaultInstance() {
        return new Quote(0L);
    }

    public static Builder newBuilder() {
        return new Builder();
    }

    public long getTotalCents() {
        return totalCents;
    }

    public static final class Builder {
        private long totalCents;

        private Builder() {}

        public Builder setTotalCents(long v) {
            this.totalCents = v;
            return this;
        }

        public Quote build() {
            return new Quote(totalCents);
        }
    }
}
