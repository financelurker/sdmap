// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.springframework.jdbc.core;

/** Placeholder with the real name. */
public class JdbcTemplate {
    public int update(String sql, Object... args) {
        return 0;
    }

    public <T> T queryForObject(String sql, Class<T> type) {
        return null;
    }
}
