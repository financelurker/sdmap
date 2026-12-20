// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.dgrpc;

import io.grpc.ClientInterceptor;
import net.devh.boot.grpc.client.interceptor.GrpcGlobalClientInterceptor;
import org.springframework.context.annotation.Configuration;

/** Declares a global client interceptor: grpc-spring applies it to every client. */
@Configuration
public class InterceptorConfig {
    @GrpcGlobalClientInterceptor
    public ClientInterceptor tracing() {
        return new TracingInterceptor();
    }
}
