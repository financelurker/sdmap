// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.lgrpc;

import io.grpc.ServerInterceptor;
import org.lognet.springboot.grpc.GRpcGlobalInterceptor;
import org.springframework.core.annotation.Order;
import org.springframework.stereotype.Component;

/** A global interceptor: LogNet applies it to every service that accepts global ones. */
@Component
@GRpcGlobalInterceptor
@Order(1)
public class MetricsInterceptor implements ServerInterceptor {}
