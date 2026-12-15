// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.sdm.grpc.app;

import io.grpc.ClientInterceptor;

/** Traces the calls on one channel. */
public class TracingInterceptor implements ClientInterceptor {}
