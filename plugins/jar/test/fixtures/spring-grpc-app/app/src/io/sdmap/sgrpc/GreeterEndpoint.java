// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.sgrpc;

import io.grpc.stub.StreamObserver;
import io.sdmap.grpc.greeter.GreeterGrpc;
import io.sdmap.grpc.greeter.HelloReply;
import io.sdmap.grpc.greeter.HelloRequest;
import org.springframework.grpc.server.service.GrpcService;

/** A service that Spring gRPC registers through its annotation. */
@GrpcService(interceptors = AuditInterceptor.class)
public class GreeterEndpoint extends GreeterGrpc.GreeterImplBase {
    private final OrderGateway orders;
    private final PricingClient pricing;

    public GreeterEndpoint(OrderGateway orders, PricingClient pricing) {
        this.orders = orders;
        this.pricing = pricing;
    }

    @Override
    public void sayHello(HelloRequest request, StreamObserver<HelloReply> responseObserver) {
        String order = orders.place(request.getName());
        responseObserver.onNext(HelloReply.of(order + pricing.quote(request.getName())));
        responseObserver.onCompleted();
    }
}
