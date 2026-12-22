// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.injection;

import org.springframework.stereotype.Component;

/** Beans of one generic interface with different type arguments. */
public interface Handler<T> {
    void handle(T item);
}

class Order {
}

class Invoice {
}

@Component
class OrderHandler implements Handler<Order> {
    @Override
    public void handle(Order item) {
    }
}

@Component
class InvoiceHandler implements Handler<Invoice> {
    @Override
    public void handle(Invoice item) {
    }
}
