// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.events.notify;

import io.sdmap.events.order.Invoices;
import org.springframework.stereotype.Component;
import org.springframework.transaction.event.TransactionPhase;
import org.springframework.transaction.event.TransactionalEventListener;

/** Hears the events of invoices in a phase of their transaction, if there is one. */
@Component
public class InvoiceMails {
    @TransactionalEventListener
    public void billed(Invoices.Billed event) {}

    @TransactionalEventListener(phase = TransactionPhase.AFTER_ROLLBACK)
    public void notBilled(Invoices.Billed event) {}

    @TransactionalEventListener
    public void drafted(Invoices.Drafted event) {}

    @TransactionalEventListener(fallbackExecution = true)
    public void draftedAnyway(Invoices.Drafted event) {}

    @TransactionalEventListener
    public void refused(Invoices.Refused event) {}

    @TransactionalEventListener(phase = TransactionPhase.AFTER_COMPLETION)
    public void refusedOrNot(Invoices.Refused event) {}
}
