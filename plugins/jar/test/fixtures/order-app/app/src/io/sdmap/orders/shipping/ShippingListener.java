// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.orders.shipping;

import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.kafka.annotation.KafkaListener;
import org.springframework.stereotype.Service;

/** Ships placed orders. */
@Service
public class ShippingListener {
    private final JdbcTemplate jdbc;

    public ShippingListener(JdbcTemplate jdbc) {
        this.jdbc = jdbc;
    }

    @KafkaListener(topics = "orders.placed")
    public void onPlaced(String order) {
        jdbc.update("INSERT INTO shipments (body) VALUES (?)", order);
    }
}
