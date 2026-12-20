// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.clients;

import org.springframework.stereotype.Service;
import org.springframework.web.client.RestClient;

/** Reads products through the catalog client, kept in a local variable. */
@Service
public class CatalogService {
    private final RestClient catalogClient;

    public CatalogService(RestClient catalogClient) {
        this.catalogClient = catalogClient;
    }

    public String products() {
        RestClient client = catalogClient;
        return client.get().uri("http://catalog/products").retrieve().body(String.class);
    }
}
