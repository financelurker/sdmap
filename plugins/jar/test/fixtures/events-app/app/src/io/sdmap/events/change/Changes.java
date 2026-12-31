// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.events.change;

import org.springframework.context.ApplicationEventPublisher;
import org.springframework.context.PayloadApplicationEvent;
import org.springframework.context.event.EventListener;
import org.springframework.core.ResolvableType;
import org.springframework.core.ResolvableTypeProvider;
import org.springframework.stereotype.Component;

/** Events with type arguments: which listener hears them depends on these. */
@Component
public class Changes {
    public static class Item {}

    public static class SpecialItem extends Item {}

    public static class Invoice {}

    /** An object of this class has forgotten its type argument. */
    public static class Changed<T> {
        public Changed(T what) {}
    }

    public static class ItemChanged extends Changed<Item> {
        public ItemChanged(Item item) {
            super(item);
        }
    }

    /** An object of this class tells its type argument. */
    public static class Created<T> implements ResolvableTypeProvider {
        private final T what;

        public Created(T what) {
            this.what = what;
        }

        @Override
        public ResolvableType getResolvableType() {
            return ResolvableType.forClassWithGenerics(getClass(), ResolvableType.forInstance(what));
        }
    }

    private final ApplicationEventPublisher publisher;

    public Changes(ApplicationEventPublisher publisher) {
        this.publisher = publisher;
    }

    public void change() {
        publisher.publishEvent(new Changed<>(new Item()));
    }

    public void changeItem() {
        publisher.publishEvent(new ItemChanged(new Item()));
    }

    public void createItem() {
        publisher.publishEvent(new Created<>(new Item()));
    }

    public void createInvoice() {
        publisher.publishEvent(new Created<>(new Invoice()));
    }

    public void create(Object what) {
        publisher.publishEvent(new Created<>(what));
    }

    public void special() {
        publisher.publishEvent(new SpecialItem());
    }

    @EventListener
    void anyChanged(Changed<?> event) {}

    @EventListener
    void itemChanged(Changed<Item> event) {}

    @EventListener
    void invoiceChanged(Changed<Invoice> event) {}

    @EventListener
    void itemCreated(Created<Item> event) {}

    @EventListener
    void invoiceCreated(Created<Invoice> event) {}

    @EventListener
    void item(PayloadApplicationEvent<Item> event) {}

    @EventListener
    void someItem(PayloadApplicationEvent<? extends Item> event) {}
}
