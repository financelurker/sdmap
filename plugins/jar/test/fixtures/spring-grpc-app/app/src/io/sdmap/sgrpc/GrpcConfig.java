// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.sgrpc;

import io.grpc.ClientInterceptor;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.core.annotation.Order;
import org.springframework.grpc.client.GlobalClientInterceptor;

/** Declares a global client interceptor: Spring gRPC applies it to every channel. */
@Configuration
public class GrpcConfig {
    @Bean
    @GlobalClientInterceptor
    @Order(5)
    public ClientInterceptor tracing() {
        return new TracingInterceptor();
    }
}
