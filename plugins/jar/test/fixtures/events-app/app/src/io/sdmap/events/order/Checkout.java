// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.events.order;

import org.springframework.stereotype.Service;

/** Hands its events to the bus. */
@Service
public class Checkout {
    private final OrderBus bus;

    public Checkout(OrderBus bus) {
        this.bus = bus;
    }

    /** A new event. */
    public void pay(long id) {
        bus.publish(new OrderPlaced(id));
    }

    /** One of two events. */
    public void close(long id, boolean paid) {
        bus.publish(paid ? new OrderPlaced(id) : new OrderCancelled(id));
    }

    /** A lambda that creates the event. */
    public void refund(long id) {
        bus.publishLater(() -> new OrderCancelled(id));
    }
}
