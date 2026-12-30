// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.clients;

import org.springframework.web.service.annotation.GetExchange;
import org.springframework.web.service.annotation.HttpExchange;

/** The client with which the code creates it says where it asks. */
@HttpExchange("/exchange")
public interface StockExchange {
    @GetExchange("/stock")
    String stock();
}
