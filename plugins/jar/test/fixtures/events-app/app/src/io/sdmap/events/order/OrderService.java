// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.events.order;

import org.springframework.context.ApplicationContext;
import org.springframework.context.ApplicationEventPublisher;
import org.springframework.stereotype.Service;

/** Publishes order events in the ways code usually does. */
@Service
public class OrderService {
    private final ApplicationEventPublisher publisher;
    private final ApplicationContext context;

    public OrderService(ApplicationEventPublisher publisher, ApplicationContext context) {
        this.publisher = publisher;
        this.context = context;
    }

    /** A new event: its class is exact. */
    public void place(long id) {
        publisher.publishEvent(new OrderPlaced(id));
    }

    /** An event from a factory method, held in a variable. */
    public void cancel(long id) {
        OrderEvent event = cancelled(id);
        publisher.publishEvent(event);
    }

    /** An event given as a parameter, published through the context. */
    public void ship(OrderShipped event) {
        context.publishEvent(event);
    }

    /** An event whose class the code does not show. */
    public void forward(Object event) {
        publisher.publishEvent(event);
    }

    private static OrderCancelled cancelled(long id) {
        return new OrderCancelled(id);
    }

    /** Events published by a method reference, one for each element of a list built in place. */
    public void placeAll(long first, long second) {
        java.util.List.of(new OrderPlaced(first), new OrderPlaced(second)).forEach(publisher::publishEvent);
    }

    /** A method reference whose events the code does not show. */
    public void forwardAll(java.util.List<Object> events) {
        events.forEach(publisher::publishEvent);
    }

    /** An event made from its class object; nothing else names its class. */
    public void restore() {
        publisher.publishEvent(make(OrderShipped.class));
    }

    private static <T> T make(Class<T> type) {
        try {
            return type.getDeclaredConstructor().newInstance();
        } catch (ReflectiveOperationException e) {
            throw new IllegalStateException(e);
        }
    }
}
