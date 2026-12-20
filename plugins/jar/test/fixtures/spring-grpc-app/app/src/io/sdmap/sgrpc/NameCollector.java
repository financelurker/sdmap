// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.sgrpc;

import io.grpc.BindableService;
import io.grpc.ServerServiceDefinition;
import io.grpc.stub.StreamObserver;
import io.sdmap.grpc.greeter.GreeterGrpc;
import io.sdmap.grpc.greeter.HelloReply;
import io.sdmap.grpc.greeter.HelloRequest;
import org.springframework.stereotype.Service;

/** A plain bean that is a BindableService: Spring gRPC registers it too. */
@Service
public class NameCollector implements GreeterGrpc.AsyncService, BindableService {
    @Override
    public StreamObserver<HelloRequest> collectNames(StreamObserver<HelloReply> responseObserver) {
        return null;
    }

    @Override
    public ServerServiceDefinition bindService() {
        return GreeterGrpc.bindService(this);
    }
}
