// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.springframework.web.reactive.function.client;

/** Placeholder with the real name and method (the real one returns a Mono). */
@FunctionalInterface
public interface ExchangeFilterFunction {
    Object filter(ClientRequest request, ExchangeFunction next);
}
