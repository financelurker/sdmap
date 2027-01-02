// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.events.module;

import com.acme.UnitOfWork;
import org.springframework.context.ApplicationEventPublisher;
import org.springframework.modulith.events.ApplicationModuleListener;
import org.springframework.scheduling.annotation.Async;
import org.springframework.stereotype.Component;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.transaction.event.TransactionalEventListener;

/** Each step hears the event of the one before it, once that has committed, and publishes the next. */
@Component
public class Steps {
    public record Ordered() {}

    public record Paid() {}

    public record Sent() {}

    public record Checked() {}

    public record Dropped() {}

    private final ApplicationEventPublisher events;

    public Steps(ApplicationEventPublisher events) {
        this.events = events;
    }

    @Transactional
    public void order() {
        events.publishEvent(new Ordered());
    }

    @ApplicationModuleListener
    public void pay(Ordered event) {
        events.publishEvent(new Paid());
    }

    @ApplicationModuleListener
    public void send(Paid event) {
        events.publishEvent(new Sent());
    }

    @ApplicationModuleListener
    public void close(Sent event) {}

    /** The map does not know the annotation of the library, which begins a transaction. */
    @UnitOfWork
    @Async
    @TransactionalEventListener
    public void check(Ordered event) {
        events.publishEvent(new Checked());
    }

    @ApplicationModuleListener
    public void report(Checked event) {}

    /** Without a transaction in the thread of its own, no one hears the next event. */
    @Async
    @TransactionalEventListener
    public void drop(Ordered event) {
        events.publishEvent(new Dropped());
    }

    @ApplicationModuleListener
    public void miss(Dropped event) {}
}
