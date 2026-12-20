// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.lgrpc;

import io.grpc.stub.StreamObserver;
import io.sdmap.grpc.greeter.GreeterGrpc;
import io.sdmap.grpc.greeter.HelloReply;
import io.sdmap.grpc.greeter.HelloRequest;
import org.springframework.stereotype.Service;

/** A bean that implements a service without `@GRpcService`: LogNet does not register it. */
@Service
public class UnregisteredGreeter extends GreeterGrpc.GreeterImplBase {
    @Override
    public StreamObserver<HelloRequest> collectNames(StreamObserver<HelloReply> responseObserver) {
        return null;
    }
}
