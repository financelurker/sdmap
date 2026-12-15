// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.sdm.lgrpc;

import io.grpc.stub.StreamObserver;
import org.lognet.springboot.grpc.GRpcService;
import org.sdm.grpc.greeter.GreeterGrpc;
import org.sdm.grpc.greeter.HelloReply;
import org.sdm.grpc.greeter.HelloRequest;

/** A service that only takes its own interceptor, without the global ones. */
@GRpcService(interceptors = AuthInterceptor.class, applyGlobalInterceptors = false)
public class InternalGreeter extends GreeterGrpc.GreeterImplBase {
    @Override
    public void streamGreetings(HelloRequest request, StreamObserver<HelloReply> responseObserver) {
        responseObserver.onCompleted();
    }
}
