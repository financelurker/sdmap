// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.grpc;

/** Placeholder with the real names. */
public abstract class ServerBuilder<T extends ServerBuilder<T>> {
    public static ServerBuilder<?> forPort(int port) {
        return null;
    }

    public abstract T addService(BindableService service);

    public abstract T addService(ServerServiceDefinition service);

    public abstract T intercept(ServerInterceptor interceptor);

    public abstract Server build();
}
