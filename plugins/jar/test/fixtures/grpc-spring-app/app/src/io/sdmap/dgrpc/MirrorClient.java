// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.dgrpc;

import net.devh.boot.grpc.client.inject.GrpcClient;
import io.sdmap.grpc.greeter.GreeterGrpc;
import io.sdmap.grpc.greeter.HelloRequest;
import org.springframework.stereotype.Service;

/**
 * Two stubs of the same type on two unconfigured clients: the bytecode does
 * not tell which one a call uses.
 */
@Service
public class MirrorClient {
    @GrpcClient("mirror-a")
    private GreeterGrpc.GreeterBlockingStub first;

    @GrpcClient("mirror-b")
    private GreeterGrpc.GreeterBlockingStub second;

    public String mirror(String name, boolean useFirst) {
        GreeterGrpc.GreeterBlockingStub stub = useFirst ? first : second;
        return stub.sayHello(HelloRequest.of(name)).getMessage();
    }
}
