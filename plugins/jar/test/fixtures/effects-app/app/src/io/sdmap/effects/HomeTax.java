// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.effects;

import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Service;

@Service
public class HomeTax implements Tax {
    private final JdbcTemplate jdbc;

    public HomeTax(JdbcTemplate jdbc) {
        this.jdbc = jdbc;
    }

    @Override
    public void add(String item) {
        jdbc.update("INSERT INTO home_tax (item) VALUES (?)", item);
    }
}
