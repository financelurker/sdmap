// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.clients;

import org.springframework.stereotype.Service;
import org.springframework.web.reactive.function.client.WebClient;

/** Reads stock levels through the WebClient bean named stockClient. */
@Service
public class StockService {
    private final WebClient stockClient;

    public StockService(WebClient stockClient) {
        this.stockClient = stockClient;
    }

    public Object level() {
        return stockClient.get().uri("http://stock/levels").retrieve();
    }
}
