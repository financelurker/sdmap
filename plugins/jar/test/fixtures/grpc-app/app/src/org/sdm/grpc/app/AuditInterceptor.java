// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.sdm.grpc.app;

import io.grpc.ServerInterceptor;

/** Audits the calls of one service. */
public class AuditInterceptor implements ServerInterceptor {}
