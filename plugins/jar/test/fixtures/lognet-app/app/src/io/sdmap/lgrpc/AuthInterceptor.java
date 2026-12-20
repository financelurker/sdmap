// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.lgrpc;

import io.grpc.ServerInterceptor;

/** An interceptor that the services name in their annotation. */
public class AuthInterceptor implements ServerInterceptor {}
