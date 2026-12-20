// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.cb;

import java.util.List;
import org.springframework.stereotype.Service;

/** Places, finds, counts, cancels and closes orders through the repository. */
@Service
public class OrderService {
    private final OrderRepository orders;

    public OrderService(OrderRepository orders) {
        this.orders = orders;
    }

    public Order place() {
        return orders.save(new Order());
    }

    public List<Order> open() {
        return orders.findByStatus("new");
    }

    public List<Order> late() {
        return orders.late();
    }

    public long total() {
        return orders.total();
    }

    public void cancel(long id) {
        orders.deleteById(id);
    }

    public int closeAll() {
        return orders.closeAll();
    }
}
