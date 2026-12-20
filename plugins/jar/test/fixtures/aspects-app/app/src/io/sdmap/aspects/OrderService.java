// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.aspects;

import java.util.Optional;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Isolation;
import org.springframework.transaction.annotation.Propagation;
import org.springframework.transaction.annotation.Transactional;

/**
 * Read-only by default, one method with its own settings: a link to each
 * method that a proxy reaches, none to private, static and final ones.
 */
@Service
@Transactional(readOnly = true)
public class OrderService {
    private final OrderRepository orders;

    public OrderService(OrderRepository orders) {
        this.orders = orders;
    }

    public Optional<Order> find(long id) {
        return orders.findById(id);
    }

    @Transactional(propagation = Propagation.REQUIRES_NEW, isolation = Isolation.SERIALIZABLE,
            timeout = 5, rollbackFor = IllegalStateException.class, transactionManager = "ordersTx")
    public Order place(Order order) {
        check(order);
        return orders.save(order);
    }

    public final void archive() {
    }

    public static OrderService none() {
        return null;
    }

    private void check(Order order) {
    }
}
