// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.dgrpc;

import io.grpc.stub.StreamObserver;
import io.sdmap.grpc.greeter.GreeterGrpc;
import io.sdmap.grpc.greeter.HelloReply;
import io.sdmap.grpc.greeter.HelloRequest;

/** A service without an annotation: a `@GrpcService` bean method creates it. */
public class CollectorService extends GreeterGrpc.GreeterImplBase {
    @Override
    public StreamObserver<HelloRequest> collectNames(StreamObserver<HelloReply> responseObserver) {
        return null;
    }
}
