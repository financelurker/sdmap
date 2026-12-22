// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.effects;

import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Service;

@Service
public class Stock {
    private final JdbcTemplate jdbc;

    public Stock(JdbcTemplate jdbc) {
        this.jdbc = jdbc;
    }

    public void reserve(String item) {
        jdbc.update("INSERT INTO reservations (item) VALUES (?)", item);
    }

    public void count(String item) {
        jdbc.queryForList("SELECT amount FROM counts WHERE item = ?", item);
    }

    public void release(String item) {
        jdbc.update("DELETE FROM reservations WHERE item = ?", item);
        throw new IllegalStateException(item);
    }
}
