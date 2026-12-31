// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.purchases;

import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Service;

/** What the methods do depends on the constants that their callers give. */
@Service
public class Closing {
    enum Step { START, END }

    private final JdbcTemplate db;
    private final Invoices invoices;

    public Closing(JdbcTemplate db, Invoices invoices) {
        this.db = db;
        this.invoices = invoices;
    }

    public void keep(long id) {
        finish(id, false);
    }

    public void drop(long id) {
        finish(id, true);
    }

    public void ask(long id, boolean remove) {
        finish(id, remove);
    }

    private void finish(long id, boolean remove) {
        if (remove) {
            invoices.cleanUp();
        } else {
            invoices.add(id);
        }
    }

    public void month() {
        step(Step.START);
        invoices.settle();
        step(Step.END);
    }

    private void step(Step step) {
        switch (step) {
            case START -> invoices.archive();
            case END -> invoices.cleanUp();
        }
    }

    public void post(long id) {
        new Posting(db, "invoice").save(id);
        new Posting(db, "account").save(id);
    }

    static class Posting {
        private final JdbcTemplate db;
        private final String table;

        Posting(JdbcTemplate db, String table) {
            this.db = db;
            this.table = table;
        }

        void save(long id) {
            db.update("insert into " + table + " (id) values (?)", id);
        }
    }
}
