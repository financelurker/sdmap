// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.clients;

import org.springframework.beans.factory.annotation.Value;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.web.client.RestClient;
import org.springframework.web.client.support.RestClientAdapter;
import org.springframework.web.service.invoker.HttpServiceProxyFactory;

/** Creates the HTTP interface. */
@Configuration
public class StockExchangeConfig {
    @Bean
    public StockExchange stockExchange(@Value("${stock.url}") String url) {
        RestClientAdapter adapter = RestClientAdapter.create(RestClient.create(url));
        return HttpServiceProxyFactory.builderFor(adapter).build().createClient(StockExchange.class);
    }
}
