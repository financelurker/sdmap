// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.clients.devh;

import net.devh.boot.grpc.client.inject.GrpcClient;
import io.sdmap.grpc.greeter.GreeterGrpc;
import io.sdmap.grpc.greeter.HelloRequest;
import org.springframework.stereotype.Service;

/** Calls the greeter through the unconfigured client "other" (grpc.client.GLOBAL.address). */
@Service
public class GlobalClient {
    @GrpcClient("other")
    private GreeterGrpc.GreeterBlockingStub stub;

    public String greet(String name) {
        return stub.sayHello(HelloRequest.of(name)).getMessage();
    }
}
