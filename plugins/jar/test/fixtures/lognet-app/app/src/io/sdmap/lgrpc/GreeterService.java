// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.lgrpc;

import io.grpc.stub.StreamObserver;
import org.lognet.springboot.grpc.GRpcService;
import io.sdmap.grpc.greeter.GreeterGrpc;
import io.sdmap.grpc.greeter.HelloReply;
import io.sdmap.grpc.greeter.HelloRequest;

/** A service that LogNet registers through its annotation. */
@GRpcService(interceptors = AuthInterceptor.class)
public class GreeterService extends GreeterGrpc.GreeterImplBase {
    private final OrderClient orders;

    public GreeterService(OrderClient orders) {
        this.orders = orders;
    }

    @Override
    public void sayHello(HelloRequest request, StreamObserver<HelloReply> responseObserver) {
        responseObserver.onNext(HelloReply.of(orders.place(request.getName())));
        responseObserver.onCompleted();
    }

    @Override
    public StreamObserver<HelloRequest> chat(StreamObserver<HelloReply> responseObserver) {
        return null;
    }
}
