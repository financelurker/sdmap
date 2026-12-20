// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.clients.spring;

import io.sdmap.grpc.greeter.GreeterGrpc;
import io.sdmap.grpc.greeter.HelloRequest;
import org.springframework.grpc.client.GrpcChannelFactory;
import org.springframework.stereotype.Service;

/** Calls the greeter on a channel named by its address, without configuration. */
@Service
public class DirectClient {
    private final GreeterGrpc.GreeterBlockingStub stub;

    public DirectClient(GrpcChannelFactory channels) {
        this.stub = GreeterGrpc.newBlockingStub(channels.createChannel("dns:///greeter:443"));
    }

    public String greet(String name) {
        return stub.sayHello(HelloRequest.of(name)).getMessage();
    }
}
