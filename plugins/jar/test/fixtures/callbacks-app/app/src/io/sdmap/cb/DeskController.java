// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.cb;

import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RestController;

/**
 * Changes orders outside of a transaction, in a request that keeps them until
 * its end: the next transaction that writes stores them.
 */
@RestController
public class DeskController {
    private final OrderRepository orders;
    private final OrderKeeper keeper;

    public DeskController(OrderRepository orders, OrderKeeper keeper) {
        this.orders = orders;
        this.keeper = keeper;
    }

    @GetMapping("/desk/saved-later")
    public void savedLater() {
        change();
        orders.findById(1L).orElseThrow().setStatus("paid");
        orders.save(new Order());
    }

    @GetMapping("/desk/saved-deeper")
    public void savedDeeper(boolean log) {
        orders.findById(1L).orElseThrow().setStatus("paid");
        if (log) {
            later();
        }
    }

    @GetMapping("/desk/saved-before")
    public void savedBefore() {
        orders.save(new Order());
        orders.findById(1L).orElseThrow().setStatus("paid");
        orders.findByStatus("paid");
        orders.findById(2L);
    }

    @GetMapping("/desk/saved-itself")
    public void savedItself() {
        Order order = orders.findById(1L).orElseThrow();
        order.setStatus("paid");
        orders.save(order);
    }

    private void change() {
        orders.findById(3L).orElseThrow().setStatus("paid");
    }

    private void later() {
        keeper.keepAlone(new Order());
    }
}
