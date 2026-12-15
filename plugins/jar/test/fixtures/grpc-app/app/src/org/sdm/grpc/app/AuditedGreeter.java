// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.sdm.grpc.app;

import io.grpc.BindableService;
import io.grpc.ServerServiceDefinition;
import io.grpc.stub.StreamObserver;
import org.sdm.grpc.greeter.GreeterGrpc;
import org.sdm.grpc.greeter.HelloReply;
import org.sdm.grpc.greeter.HelloRequest;

/** A greeter written against the newer AsyncService interface; nothing registers it. */
public class AuditedGreeter implements GreeterGrpc.AsyncService, BindableService {
    @Override
    public StreamObserver<HelloRequest> collectNames(StreamObserver<HelloReply> responseObserver) {
        return null;
    }

    @Override
    public ServerServiceDefinition bindService() {
        return GreeterGrpc.bindService(this);
    }
}
