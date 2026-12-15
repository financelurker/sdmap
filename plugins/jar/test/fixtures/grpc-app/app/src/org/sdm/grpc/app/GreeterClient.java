// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.sdm.grpc.app;

import java.util.Iterator;
import org.sdm.grpc.greeter.GreeterGrpc;
import org.sdm.grpc.greeter.HelloReply;
import org.sdm.grpc.greeter.HelloRequest;

/** Calls the greeter through a stub it is given, as a framework would inject it. */
public class GreeterClient {
    private final GreeterGrpc.GreeterBlockingStub stub;

    public GreeterClient(GreeterGrpc.GreeterBlockingStub stub) {
        this.stub = stub;
    }

    public String greet(String name) {
        Iterator<HelloReply> replies = stub.streamGreetings(HelloRequest.of(name));
        return stub.sayHello(HelloRequest.newBuilder().setName(name).build()).getMessage() + replies.hasNext();
    }
}
