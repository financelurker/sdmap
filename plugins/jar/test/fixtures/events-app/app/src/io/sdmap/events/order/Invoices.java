// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.events.order;

import org.springframework.context.ApplicationEventPublisher;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.EnableTransactionManagement;
import org.springframework.transaction.annotation.Transactional;

/** Publishes events in a transaction that commits, in one that does not, and in none. */
@Service
@EnableTransactionManagement
public class Invoices {
    public record Billed() {}

    public record Drafted() {}

    public record Refused() {}

    private final ApplicationEventPublisher publisher;

    public Invoices(ApplicationEventPublisher publisher) {
        this.publisher = publisher;
    }

    @Transactional
    public void bill() {
        publisher.publishEvent(new Billed());
    }

    public void draft() {
        publisher.publishEvent(new Drafted());
    }

    @Transactional
    public void refuse() {
        publisher.publishEvent(new Refused());
        throw new IllegalStateException();
    }
}
