// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.cb;

import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Propagation;
import org.springframework.transaction.annotation.Transactional;

/** Loads orders, and changes one that it is given. */
@Service
public class OrderClerk {
    private final OrderRepository orders;

    public OrderClerk(OrderRepository orders) {
        this.orders = orders;
    }

    public Order load(long id) {
        return orders.findById(id).orElseThrow();
    }

    @Transactional(propagation = Propagation.REQUIRES_NEW)
    public Order loadAlone(long id) {
        return orders.findById(id).orElseThrow();
    }

    void pay(Order order) {
        order.setStatus("paid");
    }
}
