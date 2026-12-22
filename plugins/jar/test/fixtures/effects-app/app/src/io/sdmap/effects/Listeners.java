// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.effects;

import org.springframework.context.event.EventListener;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Component;
import org.springframework.transaction.event.TransactionalEventListener;

@Component
public class Listeners {
    private final JdbcTemplate jdbc;

    public Listeners(JdbcTemplate jdbc) {
        this.jdbc = jdbc;
    }

    @EventListener
    public void onShipped(Shipped event) {
        jdbc.update("INSERT INTO notifications (item) VALUES (?)", event.item());
    }

    /** Runs after the publisher's transaction, so after everything the publisher writes. */
    @TransactionalEventListener
    public void afterShipped(Shipped event) {
        jdbc.update("INSERT INTO mails (item) VALUES (?)", event.item());
    }

    /** Writes a table that the publisher writes itself too. */
    @EventListener
    public void onReturned(Returned event) {
        jdbc.update("UPDATE stock SET amount = amount + 1 WHERE item = ?", event.item());
        jdbc.update("INSERT INTO return_log (item) VALUES (?)", event.item());
    }
}
