// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.grpc.stub;

import io.grpc.CallOptions;
import io.grpc.Channel;

/** Placeholder with the real name. */
public abstract class AbstractBlockingStub<S extends AbstractBlockingStub<S>>
        extends AbstractStub<S> {
    protected AbstractBlockingStub(Channel channel, CallOptions callOptions) {
        super(channel, callOptions);
    }
}
