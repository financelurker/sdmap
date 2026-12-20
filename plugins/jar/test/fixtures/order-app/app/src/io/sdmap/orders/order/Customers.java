// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.orders.order;

import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Repository;

/** The customers table. */
@Repository
public class Customers {
    private final JdbcTemplate jdbc;

    public Customers(JdbcTemplate jdbc) {
        this.jdbc = jdbc;
    }

    public boolean isActive(String order) {
        return !jdbc.queryForList("SELECT id FROM customers WHERE active AND id = ?", order).isEmpty();
    }
}
