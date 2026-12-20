// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.clients;

import org.springframework.stereotype.Service;
import org.springframework.web.client.RestTemplate;

/** Places an order twice through the same client, on two lines. */
@Service
public class OrderPlacer {
    private final RestTemplate paymentClient;

    public OrderPlacer(RestTemplate paymentClient) {
        this.paymentClient = paymentClient;
    }

    public String placeTwice(String order) {
        String first = paymentClient.postForObject("http://orders/orders", order.trim(), String.class);
        String second = paymentClient.postForObject("http://orders/orders", first + order, String.class);
        return first + second;
    }
}
