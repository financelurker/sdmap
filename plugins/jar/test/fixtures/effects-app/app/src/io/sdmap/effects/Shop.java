// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.effects;

import java.util.List;
import org.springframework.context.ApplicationEventPublisher;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RestController;

/** Each method makes its effects in an order that a list sorted by type or name gets wrong. */
@RestController
public class Shop {
    private final JdbcTemplate jdbc;
    private final Stock stock;
    private final Carrier carrier;
    private final List<Tax> taxes;
    private final ApplicationEventPublisher events;

    public Shop(
            JdbcTemplate jdbc,
            Stock stock,
            Carrier carrier,
            List<Tax> taxes,
            ApplicationEventPublisher events) {
        this.jdbc = jdbc;
        this.stock = stock;
        this.carrier = carrier;
        this.taxes = taxes;
        this.events = events;
    }

    /** A write, a call, a read and a write; then calls by dispatch to one bean and to two. */
    @PostMapping("/orders")
    public String place(String item) {
        jdbc.update("INSERT INTO orders (item) VALUES (?)", item);
        stock.reserve(item);
        jdbc.queryForList("SELECT price FROM prices WHERE item = ?", item);
        jdbc.update("INSERT INTO invoices (item) VALUES (?)", item);
        carrier.book(item);
        for (Tax tax : taxes) {
            tax.add(item);
        }
        return "ok";
    }

    /** A table read and then written, a loop, and the table written again after another one. */
    @PostMapping("/restock")
    public String restock(List<String> items) {
        jdbc.queryForList("SELECT item FROM stock");
        for (String item : items) {
            jdbc.update("UPDATE stock SET amount = amount + 1 WHERE item = ?", item);
            stock.count(item);
        }
        jdbc.update("INSERT INTO restocks (n) VALUES (1)");
        jdbc.update("UPDATE stock SET checked = true");
        return "ok";
    }

    /** try, catch and finally: the compiler copies the finally block in front of the catch. */
    @PostMapping("/cancel")
    public String cancel(String item) {
        try {
            jdbc.update("UPDATE orders SET state = 'cancelled' WHERE item = ?", item);
            stock.release(item);
        } catch (IllegalStateException e) {
            jdbc.update("INSERT INTO failures (item) VALUES (?)", item);
        } finally {
            jdbc.update("INSERT INTO audit (item) VALUES (?)", item);
        }
        return "ok";
    }

    /** A lambda that is written first and runs after the write below it. */
    @PostMapping("/clear")
    public String clear(String item) {
        Runnable later = () -> jdbc.update("TRUNCATE TABLE drafts");
        jdbc.update("DELETE FROM prices WHERE item = ?", item);
        later.run();
        return "ok";
    }

    /** A private method between two writes publishes an event and calls a bean. */
    @Transactional
    @PostMapping("/ship")
    public String ship(String item) {
        jdbc.update("INSERT INTO shipments (item) VALUES (?)", item);
        announce(item);
        jdbc.update("INSERT INTO labels (item) VALUES (?)", item);
        return "ok";
    }

    private void announce(String item) {
        jdbc.update("INSERT INTO outbox (item) VALUES (?)", item);
        events.publishEvent(new Shipped(item));
        stock.count(item);
    }

    /** The listener of the event writes the stock before the method writes it itself. */
    @PostMapping("/returns")
    public String takeBack(String item) {
        events.publishEvent(new Returned(item));
        jdbc.update("UPDATE stock SET amount = amount + 1 WHERE item = ?", item);
        jdbc.update("INSERT INTO refunds (item) VALUES (?)", item);
        return "ok";
    }
}
