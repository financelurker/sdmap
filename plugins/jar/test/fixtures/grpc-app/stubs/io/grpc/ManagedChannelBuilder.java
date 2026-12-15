// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.grpc;

/** Placeholder with the real names of the factory methods. */
public abstract class ManagedChannelBuilder<T extends ManagedChannelBuilder<T>> {
    public static ManagedChannelBuilder<?> forTarget(String target) {
        return null;
    }

    public static ManagedChannelBuilder<?> forAddress(String name, int port) {
        return null;
    }

    public abstract T usePlaintext();

    public abstract T intercept(ClientInterceptor... interceptors);

    public abstract ManagedChannel build();
}
