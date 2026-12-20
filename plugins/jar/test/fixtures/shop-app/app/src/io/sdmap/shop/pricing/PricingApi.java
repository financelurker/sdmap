// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.shop.pricing;

import org.springframework.web.service.annotation.GetExchange;
import org.springframework.web.service.annotation.HttpExchange;
import org.springframework.web.service.annotation.PostExchange;

/** The pricing service, as a declarative HTTP interface. */
@HttpExchange(url = "${pricing.url}", value = "/prices")
public interface PricingApi {
    @GetExchange("/{sku}")
    String price(String sku);

    @PostExchange
    String quote(String request);
}
