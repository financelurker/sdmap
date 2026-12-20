// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.sgrpc;

import io.grpc.ServerInterceptor;

/** A server interceptor that one service names in its annotation. */
public class AuditInterceptor implements ServerInterceptor {}
