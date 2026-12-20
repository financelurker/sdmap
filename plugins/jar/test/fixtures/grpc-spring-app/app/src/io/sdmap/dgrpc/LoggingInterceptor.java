// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.dgrpc;

import io.grpc.ServerInterceptor;
import net.devh.boot.grpc.server.interceptor.GrpcGlobalServerInterceptor;
import org.springframework.core.annotation.Order;

/** A global server interceptor: grpc-spring applies it to every service. */
@GrpcGlobalServerInterceptor
@Order(20)
public class LoggingInterceptor implements ServerInterceptor {}
