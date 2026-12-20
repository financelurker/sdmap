// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.sgrpc;

import io.grpc.ClientInterceptor;

/** A client interceptor; GrpcConfig declares it as a global bean. */
public class TracingInterceptor implements ClientInterceptor {}
