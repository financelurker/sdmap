// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.sdm.clients.plain;

import io.grpc.ManagedChannel;
import io.grpc.ManagedChannelBuilder;
import org.sdm.grpc.greeter.GreeterGrpc;
import org.sdm.grpc.greeter.HelloRequest;

/** Calls the greeter on a channel built for a constant host and port. */
public class AddressClient {
    private final GreeterGrpc.GreeterBlockingStub stub;

    public AddressClient() {
        ManagedChannel channel = ManagedChannelBuilder.forAddress("greeter", 9090).usePlaintext().build();
        this.stub = GreeterGrpc.newBlockingStub(channel);
    }

    public String greet(String name) {
        return stub.sayHello(HelloRequest.of(name)).getMessage();
    }
}
