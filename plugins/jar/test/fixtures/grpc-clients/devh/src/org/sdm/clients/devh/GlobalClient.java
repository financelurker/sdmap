// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.sdm.clients.devh;

import net.devh.boot.grpc.client.inject.GrpcClient;
import org.sdm.grpc.greeter.GreeterGrpc;
import org.sdm.grpc.greeter.HelloRequest;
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
