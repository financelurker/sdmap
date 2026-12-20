// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.shop.order;

import org.springframework.boot.web.client.RestTemplateBuilder;
import org.springframework.http.HttpMethod;
import org.springframework.stereotype.Service;
import org.springframework.web.client.RestTemplate;

/** Calls the shop's own endpoints through its service name. */
@Service
public class OrderSelfCheck {
    private final RestTemplate rest;

    public OrderSelfCheck(RestTemplateBuilder builder) {
        this.rest = builder.rootUri("http://shop/api").build();
    }

    public String check(long id) {
        return rest.getForObject("/orders/{id}", String.class, id);
    }

    public void cancel(long id) {
        rest.exchange("/orders/{id}", HttpMethod.DELETE, null, Void.class, id);
    }

    public String audit(String text) {
        return rest.postForObject("http://audit.example/entries?token=x", text, String.class);
    }
}
