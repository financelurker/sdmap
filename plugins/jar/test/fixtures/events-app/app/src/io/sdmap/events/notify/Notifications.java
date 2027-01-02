// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.events.notify;

import io.sdmap.events.order.OrderCancelled;
import io.sdmap.events.order.OrderEvent;
import io.sdmap.events.order.OrderPlaced;
import io.sdmap.events.order.OrderShipped;
import java.util.List;
import java.util.concurrent.CompletableFuture;
import org.springframework.boot.context.event.ApplicationReadyEvent;
import org.springframework.context.PayloadApplicationEvent;
import org.springframework.context.event.EventListener;
import org.springframework.modulith.events.ApplicationModuleListener;
import org.springframework.scheduling.annotation.Async;
import org.springframework.stereotype.Component;
import org.springframework.transaction.event.TransactionPhase;
import org.springframework.transaction.event.TransactionalEventListener;

/** Listens to order events in the ways Spring offers. */
@Component
public class Notifications {
    @EventListener
    public void placed(OrderPlaced event) {
        mail("placed");
    }

    @EventListener(classes = OrderCancelled.class, condition = "#root.event.id > 0")
    public void cancelled() {
        mail("cancelled");
    }

    @Async
    @EventListener
    public void any(OrderEvent event) {
        mail("any");
    }

    @TransactionalEventListener(phase = TransactionPhase.AFTER_ROLLBACK)
    public void rolledBack(OrderPlaced event) {
        mail("rolled back");
    }

    @ApplicationModuleListener
    public void inModule(OrderPlaced event) {
        mail("module");
    }

    @EventListener
    public OrderShipped shipOnPlace(OrderPlaced event) {
        return new OrderShipped(this);
    }

    @EventListener
    public void ready(ApplicationReadyEvent event) {
        mail("ready");
    }

    @EventListener
    public List<OrderShipped> shipAll(OrderCancelled event) {
        return List.of(new OrderShipped(this));
    }

    /** Spring gets no value of an asynchronous method, unless it is a future. */
    @Async
    @EventListener
    public OrderShipped shipUnheard(OrderCancelled event) {
        return new OrderShipped(this);
    }

    @Async
    @EventListener
    public CompletableFuture<OrderShipped> shipLater(OrderCancelled event) {
        return CompletableFuture.completedFuture(new OrderShipped(this));
    }

    @EventListener
    public void payload(PayloadApplicationEvent<OrderPlaced> event) {
        mail("payload");
    }

    private void mail(String text) {}
}
