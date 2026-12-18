// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.springframework.web.server;

/** Placeholder with the real name. */
public interface WebFilterChain {
    reactor.core.publisher.Mono<Void> filter(ServerWebExchange exchange);
}
