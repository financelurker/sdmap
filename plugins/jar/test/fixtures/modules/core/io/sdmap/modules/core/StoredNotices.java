// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.modules.core;

import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Service;

/** Reads a table and tells the audit of another module. */
@Service
public class StoredNotices implements Notices {
    private final JdbcTemplate jdbc;
    private final Audit audit;

    public StoredNotices(JdbcTemplate jdbc, Audit audit) {
        this.jdbc = jdbc;
        this.audit = audit;
    }

    @Override
    public Notice find(String id) {
        audit.seen(id);
        Notice notice = new Notice();
        notice.setTitle(String.valueOf(jdbc.queryForList("select title from notice where id = ?", id)));
        return notice;
    }
}
