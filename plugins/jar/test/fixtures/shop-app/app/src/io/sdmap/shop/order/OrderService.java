// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.shop.order;

import java.util.List;
import java.util.Map;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.jdbc.core.simple.SimpleJdbcCall;
import org.springframework.stereotype.Service;

/**
 * Uses the repository's own, inherited and base class methods, plain JDBC with constant and
 * assembled SQL, and a stored function.
 */
@Service
public class OrderService {
    private final OrderRepository orders;
    private final JdbcTemplate jdbc;

    public OrderService(OrderRepository orders, JdbcTemplate jdbc) {
        this.orders = orders;
        this.jdbc = jdbc;
    }

    public PurchaseOrder place(PurchaseOrder order) {
        return orders.save(order);
    }

    public boolean known(long id) {
        return orders.findById(id).isPresent();
    }

    public List<PurchaseOrder> open() {
        return orders.findByStatus("new");
    }

    public List<Map<String, Object>> notes() {
        return jdbc.queryForList("SELECT id, note FROM shop.order_audit WHERE id > ?", 0);
    }

    public int forget() {
        return jdbc.update("DELETE FROM shop.order_audit WHERE note IS NULL");
    }

    public void reload(PurchaseOrder order) {
        orders.reload(order);
    }

    public int archiveAll() {
        return orders.archiveAll();
    }

    public PurchaseOrder require(long id) {
        return orders.require(id);
    }

    public List<Map<String, Object>> notesWhere(String condition) {
        return jdbc.queryForList("SELECT id, note FROM shop.order_audit WHERE " + condition);
    }

    public List<Map<String, Object>> withOrders() {
        return jdbc.queryForList("SELECT a.note, o.status FROM shop.order_audit a, shop.orders o WHERE a.order_id = o.id");
    }

    public Map<String, Object> placeDirect(String customer) {
        return new SimpleJdbcCall(jdbc).withSchemaName("shop").withFunctionName("place_order").execute(customer);
    }
}
