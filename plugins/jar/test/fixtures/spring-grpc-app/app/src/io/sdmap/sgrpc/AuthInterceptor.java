// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.sgrpc;

import io.grpc.ServerInterceptor;
import org.springframework.core.annotation.Order;
import org.springframework.grpc.server.GlobalServerInterceptor;
import org.springframework.stereotype.Component;

/** A global server interceptor: Spring gRPC applies it to every service. */
@Component
@GlobalServerInterceptor
@Order(10)
public class AuthInterceptor implements ServerInterceptor {}
