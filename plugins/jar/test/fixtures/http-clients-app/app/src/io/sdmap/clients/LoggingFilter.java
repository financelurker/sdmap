// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.clients;

import org.springframework.web.reactive.function.client.ClientRequest;
import org.springframework.web.reactive.function.client.ExchangeFilterFunction;
import org.springframework.web.reactive.function.client.ExchangeFunction;

/** Logs each exchange of a WebClient. */
public class LoggingFilter implements ExchangeFilterFunction {
    @Override
    public Object filter(ClientRequest request, ExchangeFunction next) {
        return next.exchange(request);
    }
}
