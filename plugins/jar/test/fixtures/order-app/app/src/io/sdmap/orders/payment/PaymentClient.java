// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.orders.payment;

import org.springframework.stereotype.Service;
import org.springframework.web.client.RestClient;

/** The payment service. */
@Service
public class PaymentClient {
    private final RestClient client = RestClient.create("http://payments");

    public Integer charge(String order) {
        return client.post().uri("/payments").body(order).retrieve().body(Integer.class);
    }
}
