// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.sdm.sgrpc;

import io.grpc.stub.StreamObserver;
import org.sdm.grpc.greeter.GreeterGrpc;
import org.sdm.grpc.greeter.HelloReply;
import org.sdm.grpc.greeter.HelloRequest;
import net.devh.boot.grpc.server.service.GrpcService;

/** A service of another framework (grpc-spring): the spring analyzer leaves it alone. */
@GrpcService
public class DevhGreeter extends GreeterGrpc.GreeterImplBase {
    @Override
    public StreamObserver<HelloRequest> chat(StreamObserver<HelloReply> responseObserver) {
        return null;
    }
}
