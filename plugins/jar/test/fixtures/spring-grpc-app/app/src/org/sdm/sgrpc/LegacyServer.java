// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.sdm.sgrpc;

import io.grpc.ServerBuilder;
import io.grpc.stub.StreamObserver;
import org.sdm.grpc.greeter.GreeterGrpc;
import org.sdm.grpc.greeter.HelloReply;
import org.sdm.grpc.greeter.HelloRequest;

/** A plain grpc-java server beside Spring gRPC; only the grpc_java analyzer links it. */
public final class LegacyServer {
    private LegacyServer() {}

    public static void start() {
        ServerBuilder.forPort(9191).addService(new LegacyGreeter()).build();
    }

    /** The service of the plain server. */
    public static class LegacyGreeter extends GreeterGrpc.GreeterImplBase {
        @Override
        public void streamGreetings(HelloRequest request, StreamObserver<HelloReply> responseObserver) {
            responseObserver.onCompleted();
        }
    }
}
