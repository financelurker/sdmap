// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.grpc.app;

import io.grpc.Server;
import io.grpc.ServerBuilder;
import io.grpc.ServerInterceptors;
import java.io.IOException;

/** Starts a plain grpc-java server with the greeter. */
public final class GrpcServer {
    private GrpcServer() {}

    public static void main(String[] args) throws IOException {
        Server server = ServerBuilder.forPort(9090)
                .addService(ServerInterceptors.intercept(new GreeterService(new OrderClient()), new AuditInterceptor()))
                .intercept(new LoggingInterceptor())
                .build();
        server.start();
    }
}
