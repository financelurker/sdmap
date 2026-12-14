// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.springframework.jdbc.core.simple;

import java.util.Map;
import org.springframework.jdbc.core.JdbcTemplate;

/** Placeholder with the real name and method names. */
public class SimpleJdbcCall {
    public SimpleJdbcCall(JdbcTemplate template) {}

    public SimpleJdbcCall withSchemaName(String name) {
        return this;
    }

    public SimpleJdbcCall withFunctionName(String name) {
        return this;
    }

    public SimpleJdbcCall withProcedureName(String name) {
        return this;
    }

    public Map<String, Object> execute(Object... args) {
        return null;
    }
}
