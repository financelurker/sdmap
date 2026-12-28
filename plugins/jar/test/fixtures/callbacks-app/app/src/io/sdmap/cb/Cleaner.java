// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.cb;

import org.springframework.jdbc.core.JdbcTemplate;

/** Its bean is a lambda that does nothing; the class that writes is no bean. */
public interface Cleaner {
    void clean(String sql);

    class Writing implements Cleaner {
        private final JdbcTemplate jdbc;

        Writing(JdbcTemplate jdbc) {
            this.jdbc = jdbc;
        }

        @Override
        public void clean(String sql) {
            jdbc.update(sql);
        }
    }
}
