// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.grpc.app;

import io.grpc.Channel;
import io.sdmap.grpc.greeter.GreeterGrpc;
import io.sdmap.grpc.greeter.HelloRequest;

/** Builds a stub on a channel that it is given, as from a framework's channel factory. */
public class FactoryClient {
    private final GreeterGrpc.GreeterFutureStub stub;

    public FactoryClient(Channel channel) {
        this.stub = GreeterGrpc.newFutureStub(channel);
    }

    public Object greet(String name) {
        return stub.sayHello(HelloRequest.of(name));
    }
}
