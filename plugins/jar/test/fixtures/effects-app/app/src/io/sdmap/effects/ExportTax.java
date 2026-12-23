// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.effects;

import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Service;

@Service
public class ExportTax implements Tax {
    private final JdbcTemplate jdbc;

    public ExportTax(JdbcTemplate jdbc) {
        this.jdbc = jdbc;
    }

    @Override
    public void add(String item) {
        jdbc.update("INSERT INTO export_tax (item) VALUES (?)", item);
    }
}
