// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.shop.order;

import org.springframework.beans.factory.annotation.Value;
import org.springframework.boot.web.client.RestTemplateBuilder;
import org.springframework.stereotype.Service;
import org.springframework.web.client.RestTemplate;

/** Calls the shop's own endpoints with URLs that the code assembles. */
@Service
public class OrderHistory {
    private final RestTemplate rest;

    @Value("${orders.archive:/archive}")
    private String archive;

    public OrderHistory(RestTemplateBuilder builder) {
        this.rest = builder.rootUri("http://shop/api").build();
    }

    public String items(long id) {
        return rest.getForObject("/orders/" + id + "/items", String.class);
    }

    public String notes(long id) {
        StringBuilder url = new StringBuilder("/orders/");
        url.append(id).append("/notes");
        return rest.getForObject(url.toString(), String.class);
    }

    public String invoice(long id) {
        return rest.getForObject(String.format("/orders/%d/invoice", id), String.class);
    }

    public String archived(long id) {
        return rest.getForObject(archive + "/" + id, String.class);
    }

    public String history(long id) {
        return fetch("/orders/" + id + "/history");
    }

    private String fetch(String path) {
        return rest.getForObject(path, String.class);
    }

    public String forward(String url) {
        return rest.getForObject(url, String.class);
    }
}
