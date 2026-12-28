// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.cb;

import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Service;

/** The only bean of its interface. */
@Service
public class JdbcRunner implements Runner {
    private final JdbcTemplate jdbc;

    public JdbcRunner(JdbcTemplate jdbc) {
        this.jdbc = jdbc;
    }

    @Override
    public void run(String sql) {
        jdbc.update(sql);
    }
}
