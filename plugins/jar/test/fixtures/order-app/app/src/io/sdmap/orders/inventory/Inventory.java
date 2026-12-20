// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.orders.inventory;

import io.sdmap.orders.order.OrderEvents;
import org.springframework.stereotype.Service;

/** Reserves items while they are in stock. */
@Service
public class Inventory {
    private final Stock stock;
    private final OrderEvents events;

    public Inventory(Stock stock, OrderEvents events) {
        this.stock = stock;
        this.events = events;
    }

    public void reserve(String item) {
        if (stock.available(item)) {
            stock.take(item);
        } else {
            events.rejected(item);
        }
    }
}
