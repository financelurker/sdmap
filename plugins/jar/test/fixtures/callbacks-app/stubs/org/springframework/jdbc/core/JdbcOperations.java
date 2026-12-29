// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.springframework.jdbc.core;

import java.util.List;
import java.util.Map;

/** Placeholder with the real name and method names. */
public interface JdbcOperations {
    <T> T execute(ConnectionCallback<T> action);

    List<Map<String, Object>> queryForList(String sql);

    int update(String sql);
}
