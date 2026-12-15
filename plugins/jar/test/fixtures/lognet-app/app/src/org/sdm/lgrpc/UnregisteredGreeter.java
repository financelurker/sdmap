// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.sdm.lgrpc;

import io.grpc.stub.StreamObserver;
import org.sdm.grpc.greeter.GreeterGrpc;
import org.sdm.grpc.greeter.HelloReply;
import org.sdm.grpc.greeter.HelloRequest;
import org.springframework.stereotype.Service;

/** A bean that implements a service without `@GRpcService`: LogNet does not register it. */
@Service
public class UnregisteredGreeter extends GreeterGrpc.GreeterImplBase {
    @Override
    public StreamObserver<HelloRequest> collectNames(StreamObserver<HelloReply> responseObserver) {
        return null;
    }
}
