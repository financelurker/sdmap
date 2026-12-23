// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.effects;

import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Service;

@Service
public class Post implements Carrier {
    private final JdbcTemplate jdbc;

    public Post(JdbcTemplate jdbc) {
        this.jdbc = jdbc;
    }

    @Override
    public void book(String item) {
        jdbc.update("INSERT INTO bookings (item) VALUES (?)", item);
    }
}
