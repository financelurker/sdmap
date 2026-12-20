// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.clients.plain;

import io.grpc.ManagedChannel;
import io.grpc.ManagedChannelBuilder;
import io.sdmap.grpc.greeter.GreeterGrpc;
import io.sdmap.grpc.greeter.HelloRequest;

/** Calls the greeter on a channel built for a constant target. */
public class TargetClient {
    private final GreeterGrpc.GreeterBlockingStub stub;

    public TargetClient() {
        ManagedChannel channel = ManagedChannelBuilder.forTarget("dns:///Greeter:443").usePlaintext().build();
        this.stub = GreeterGrpc.newBlockingStub(channel);
    }

    public String greet(String name) {
        return stub.sayHello(HelloRequest.of(name)).getMessage();
    }
}
