// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.orders.inventory;

import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Repository;

/** The inventory table. */
@Repository
public class Stock {
    private final JdbcTemplate jdbc;

    public Stock(JdbcTemplate jdbc) {
        this.jdbc = jdbc;
    }

    public boolean available(String item) {
        return !jdbc.queryForList("SELECT item FROM inventory WHERE quantity > 0 AND item = ?", item).isEmpty();
    }

    public void take(String item) {
        jdbc.update("UPDATE inventory SET quantity = quantity - 1 WHERE item = ?", item);
    }
}
