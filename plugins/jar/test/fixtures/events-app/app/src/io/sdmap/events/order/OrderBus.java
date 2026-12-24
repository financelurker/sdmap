// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.events.order;

import java.util.List;
import java.util.function.Supplier;
import org.springframework.context.ApplicationEventPublisher;
import org.springframework.context.event.ApplicationEventMulticaster;
import org.springframework.stereotype.Service;

/** A publisher of the application's own: the event classes are known where the events come from. */
@Service
public class OrderBus {
    private final ApplicationEventPublisher publisher;
    private final ApplicationEventMulticaster multicaster;

    public OrderBus(ApplicationEventPublisher publisher, ApplicationEventMulticaster multicaster) {
        this.publisher = publisher;
        this.multicaster = multicaster;
    }

    /** Publishes what its callers pass. */
    public void publish(OrderEvent event) {
        publisher.publishEvent(event);
    }

    /** Publishes what the supplier of its caller gives. */
    public void publishLater(Supplier<OrderEvent> event) {
        publisher.publishEvent(event.get());
    }

    /** Events collected before: only their base type is known. */
    public void flush(List<OrderEvent> pending) {
        for (OrderEvent event : pending) {
            publisher.publishEvent(event);
        }
    }

    /** Through the multicaster. */
    public void multicast(Object source) {
        multicaster.multicastEvent(new OrderShipped(source));
    }
}
