// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.sgrpc;

import io.grpc.stub.StreamObserver;
import io.sdmap.grpc.greeter.GreeterGrpc;
import io.sdmap.grpc.greeter.HelloReply;
import io.sdmap.grpc.greeter.HelloRequest;
import net.devh.boot.grpc.server.service.GrpcService;

/** A service of another framework (grpc-spring): the spring analyzer leaves it alone. */
@GrpcService
public class DevhGreeter extends GreeterGrpc.GreeterImplBase {
    @Override
    public StreamObserver<HelloRequest> chat(StreamObserver<HelloReply> responseObserver) {
        return null;
    }
}
