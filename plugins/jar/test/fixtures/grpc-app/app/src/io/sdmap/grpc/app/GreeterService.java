// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.grpc.app;

import io.grpc.stub.StreamObserver;
import io.sdmap.grpc.greeter.GreeterGrpc;
import io.sdmap.grpc.greeter.HelloReply;
import io.sdmap.grpc.greeter.HelloRequest;

/** Serves three of the four methods of the greeter; the fourth stays unimplemented. */
public class GreeterService extends GreeterGrpc.GreeterImplBase {
    private final OrderClient orders;

    public GreeterService(OrderClient orders) {
        this.orders = orders;
    }

    @Override
    public void sayHello(HelloRequest request, StreamObserver<HelloReply> responseObserver) {
        String order = orders.place(request.getName());
        responseObserver.onNext(HelloReply.of("Hello " + request.getName() + ", order " + order));
        responseObserver.onCompleted();
    }

    @Override
    public void streamGreetings(HelloRequest request, StreamObserver<HelloReply> responseObserver) {
        responseObserver.onNext(HelloReply.of("Hello"));
        responseObserver.onNext(HelloReply.of(request.getName()));
        responseObserver.onCompleted();
    }

    @Override
    public StreamObserver<HelloRequest> chat(StreamObserver<HelloReply> responseObserver) {
        return new StreamObserver<>() {
            @Override
            public void onNext(HelloRequest value) {
                responseObserver.onNext(HelloReply.of(value.getName()));
            }

            @Override
            public void onError(Throwable t) {
                responseObserver.onError(t);
            }

            @Override
            public void onCompleted() {
                responseObserver.onCompleted();
            }
        };
    }

    /** Not a gRPC method: same name, other parameters. */
    public void sayHello(String name) {}
}
