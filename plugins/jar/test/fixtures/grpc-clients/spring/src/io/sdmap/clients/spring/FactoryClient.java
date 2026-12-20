// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.clients.spring;

import io.sdmap.grpc.greeter.GreeterGrpc;
import io.sdmap.grpc.greeter.HelloRequest;
import org.springframework.grpc.client.GrpcChannelFactory;
import org.springframework.stereotype.Service;

/** Calls the greeter on the channel "legacy" (Spring gRPC 1.0's channels.<name>.address). */
@Service
public class FactoryClient {
    private final GreeterGrpc.GreeterBlockingStub stub;

    public FactoryClient(GrpcChannelFactory channels) {
        this.stub = GreeterGrpc.newBlockingStub(channels.createChannel("legacy"));
    }

    public String greet(String name) {
        return stub.sayHello(HelloRequest.of(name)).getMessage();
    }
}
