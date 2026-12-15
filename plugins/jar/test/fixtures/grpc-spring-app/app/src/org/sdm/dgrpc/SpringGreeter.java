// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.sdm.dgrpc;

import io.grpc.stub.StreamObserver;
import org.sdm.grpc.greeter.GreeterGrpc;
import org.sdm.grpc.greeter.HelloReply;
import org.sdm.grpc.greeter.HelloRequest;
import org.springframework.grpc.server.service.GrpcService;

/** A service of another framework (Spring gRPC): the grpc_spring analyzer leaves it alone. */
@GrpcService
public class SpringGreeter extends GreeterGrpc.GreeterImplBase {
    @Override
    public void streamGreetings(HelloRequest request, StreamObserver<HelloReply> responseObserver) {
        responseObserver.onCompleted();
    }
}
