// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.sgrpc;

import io.sdmap.grpc.greeter.GreeterGrpc;
import io.sdmap.grpc.greeter.HelloRequest;
import org.springframework.grpc.client.GrpcChannelFactory;
import org.springframework.stereotype.Service;

/** Builds a stub on a channel from Spring gRPC's channel factory. */
@Service
public class PricingClient {
    private final GreeterGrpc.GreeterBlockingStub stub;

    public PricingClient(GrpcChannelFactory channels) {
        this.stub = GreeterGrpc.newBlockingStub(channels.createChannel("pricing"));
    }

    public String quote(String name) {
        return stub.sayHello(HelloRequest.of(name)).getMessage();
    }
}
