// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.springframework.data.jdbc.core;

public class JdbcAggregateTemplate {
    public <T> T insert(T instance) {
        return instance;
    }

    public <T> T findById(Object id, Class<T> type) {
        return null;
    }

    public long count(Class<?> type) {
        return 0;
    }

    public void deleteAll(Class<?> type) {}
}
