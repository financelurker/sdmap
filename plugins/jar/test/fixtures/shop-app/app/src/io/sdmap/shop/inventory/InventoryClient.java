// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.shop.inventory;

import org.springframework.beans.factory.annotation.Value;
import org.springframework.stereotype.Service;
import org.springframework.web.client.RestClient;

/** The inventory service, whose base URL is configured. */
@Service
public class InventoryClient {
    private final RestClient client;

    public InventoryClient(@Value("${inventory.url}") String baseUrl) {
        this.client = RestClient.builder().baseUrl(baseUrl).build();
    }

    public Integer stock(long id) {
        return client.get().uri("/items/{id}/stock", id).retrieve().body(Integer.class);
    }

    public void reserve(long id) {
        client.post().uri("/items/{id}/reservations", id).body("one").retrieve();
    }
}
