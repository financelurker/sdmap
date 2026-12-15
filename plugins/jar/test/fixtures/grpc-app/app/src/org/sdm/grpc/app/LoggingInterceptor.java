// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.sdm.grpc.app;

import io.grpc.ServerInterceptor;

/** Logs the calls of every service of the server. */
public class LoggingInterceptor implements ServerInterceptor {}
