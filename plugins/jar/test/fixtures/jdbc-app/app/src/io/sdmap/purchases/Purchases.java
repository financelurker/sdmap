// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.purchases;

import org.springframework.data.jdbc.core.JdbcAggregateTemplate;
import org.springframework.stereotype.Service;

@Service
public class Purchases {
    private final OrderRepository orders;
    private final JdbcAggregateTemplate template;

    public Purchases(OrderRepository orders, JdbcAggregateTemplate template) {
        this.orders = orders;
        this.template = template;
    }

    public Order store(Order order) {
        return orders.save(order);
    }

    public void remove(Long id) {
        orders.deleteById(id);
    }

    public Order load(Long id) {
        return template.findById(id, Order.class);
    }

    public long customers() {
        return template.count(Customer.class);
    }

    public void create() {
        template.insert(new Order());
    }

    public void insert(Order order) {
        template.insert(order);
    }

    public void clear() {
        template.deleteAll(Order.class);
    }

    public void open() {
        put(new Order());
    }

    private void put(Object aggregate) {
        template.insert(aggregate);
    }

    public Order loadTyped(Long id) {
        return typed(id, Order.class);
    }

    private <T> T typed(Long id, Class<T> type) {
        return template.findById(id, type);
    }
}
