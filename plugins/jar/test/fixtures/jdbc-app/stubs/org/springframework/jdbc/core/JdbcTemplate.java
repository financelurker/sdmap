// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.springframework.jdbc.core;

import java.util.List;
import java.util.Map;

public class JdbcTemplate {
    public int update(String sql, Object... args) { return 0; }

    public List<Map<String, Object>> queryForList(String sql, Object... args) { return null; }

    public <T> T queryForObject(String sql, Class<T> type) { return null; }
}
