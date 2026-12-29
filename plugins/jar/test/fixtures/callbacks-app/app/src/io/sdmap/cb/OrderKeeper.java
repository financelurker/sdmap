// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.cb;

import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Propagation;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.transaction.support.TransactionTemplate;

/** Stores orders in transactions of its own, of its callers and of templates. */
@Service
public class OrderKeeper implements Keeping {
    private final OrderRepository orders;
    private final ArchiveRepository archive;
    private final TransactionTemplate template;

    public OrderKeeper(
            OrderRepository orders, ArchiveRepository archive, TransactionTemplate template) {
        this.orders = orders;
        this.archive = archive;
        this.template = template;
    }

    /** Only possible: ReadingService calls it in a transaction that only reads. */
    @Override
    @Transactional
    public void keep(Order order) {
        orders.save(order);
    }

    @Override
    @Transactional(propagation = Propagation.REQUIRES_NEW)
    public void keepAlone(Order order) {
        orders.save(order);
    }

    public void inArchive(Order order) {
        archive.save(order);
    }

    /** Only possible: the code sets the template to read only. */
    public void inTemplate(Order order) {
        template.setReadOnly(true);
        template.executeWithoutResult(status -> orders.save(order));
    }
}
