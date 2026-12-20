// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.dgrpc;

import net.devh.boot.grpc.client.inject.GrpcClient;
import io.sdmap.grpc.greeter.GreeterGrpc;
import io.sdmap.grpc.greeter.HelloRequest;
import org.springframework.stereotype.Service;

/** Calls the pricing service through a stub injected into a `@GrpcClient` field. */
@Service
public class PricingClient {
    @GrpcClient(value = "pricing", interceptors = RetryInterceptor.class)
    private GreeterGrpc.GreeterBlockingStub stub;

    public String quote(String name) {
        return stub.sayHello(HelloRequest.of(name)).getMessage();
    }
}
