// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.grpc.stub;

import io.grpc.CallOptions;
import io.grpc.Channel;

/** Placeholder with the real names that generated code uses. */
public abstract class AbstractStub<S extends AbstractStub<S>> {
    protected AbstractStub(Channel channel, CallOptions callOptions) {}

    protected abstract S build(Channel channel, CallOptions callOptions);

    public final Channel getChannel() {
        return null;
    }

    public final CallOptions getCallOptions() {
        return null;
    }

    public static <T extends AbstractStub<T>> T newStub(StubFactory<T> factory, Channel channel) {
        return factory.newStub(channel, null);
    }

    /** A factory of stubs. */
    public interface StubFactory<T extends AbstractStub<T>> {
        T newStub(Channel channel, CallOptions callOptions);
    }
}
