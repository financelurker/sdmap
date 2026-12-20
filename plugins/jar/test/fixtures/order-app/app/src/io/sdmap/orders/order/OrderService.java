// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.orders.order;

import io.sdmap.orders.inventory.Inventory;
import io.sdmap.orders.payment.PaymentClient;
import org.springframework.stereotype.Service;

/** Places an order: checks the customer, reserves the items, charges and stores it. */
@Service
public class OrderService {
    private final Customers customers;
    private final Inventory inventory;
    private final PaymentClient payments;
    private final Orders orders;
    private final OrderEvents events;

    public OrderService(
            Customers customers,
            Inventory inventory,
            PaymentClient payments,
            Orders orders,
            OrderEvents events) {
        this.customers = customers;
        this.inventory = inventory;
        this.payments = payments;
        this.orders = orders;
        this.events = events;
    }

    public boolean place(String order) {
        boolean active = customers.isActive(order);
        if (!active) {
            events.rejected(order);
            return false;
        }
        for (String item : order.split(",")) {
            inventory.reserve(item);
        }
        Integer status = payments.charge(order);
        if (status == null) {
            throw new IllegalStateException("payment failed");
        }
        orders.save(order);
        if (order.endsWith("express")) {
            events.placed(order);
        }
        return true;
    }
}
