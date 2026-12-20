// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.clients.spring;

import io.sdmap.grpc.greeter.GreeterGrpc;
import io.sdmap.grpc.greeter.HelloRequest;
import org.springframework.stereotype.Service;

/** Calls the greeter through the stub that @ImportGrpcClients provides. */
@Service
public class ImportedClient {
    private final GreeterGrpc.GreeterFutureStub stub;

    public ImportedClient(GreeterGrpc.GreeterFutureStub stub) {
        this.stub = stub;
    }

    public Object greet(String name) {
        return stub.sayHello(HelloRequest.of(name));
    }
}
