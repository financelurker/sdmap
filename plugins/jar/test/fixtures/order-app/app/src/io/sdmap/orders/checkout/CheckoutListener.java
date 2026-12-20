// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.orders.checkout;

import io.sdmap.orders.order.OrderService;
import org.springframework.kafka.annotation.KafkaListener;
import org.springframework.stereotype.Service;

/** Places the order of a checked out cart. */
@Service
public class CheckoutListener {
    private final OrderService service;

    public CheckoutListener(OrderService service) {
        this.service = service;
    }

    @KafkaListener(topics = "cart.checked-out")
    public void onCheckout(String cart) {
        if (cart.startsWith("complete")) {
            service.place(cart);
        }
    }
}
