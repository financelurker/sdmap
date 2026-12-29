// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.cb;

import jakarta.persistence.EntityManager;
import java.io.IOException;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

/** Stores orders in a transaction that only reads: what is written may be lost. */
@Service
@Transactional(readOnly = true)
public class ReadingService {
    private final OrderRepository orders;
    private final EntityManager entities;
    private final Keeping keeper;
    private final OrderExport export;

    public ReadingService(
            OrderRepository orders, EntityManager entities, Keeping keeper, OrderExport export) {
        this.orders = orders;
        this.entities = entities;
        this.keeper = keeper;
        this.export = export;
    }

    public void save(Order order) {
        orders.save(order);
    }

    public void bulk() {
        orders.closeAll();
    }

    public void persist(Order order) {
        entities.persist(order);
    }

    public void inner(Order order) {
        keeper.keep(order);
    }

    /** The order may be lost, the file is written. */
    public void export(Order order) throws IOException {
        export.export(order);
    }

    /** Stored: the called method begins a transaction of its own. */
    public void alone(Order order) {
        keeper.keepAlone(order);
    }

    /** Stored: the annotation of the method counts, not that of the class. */
    @Transactional
    public void stored(Order order) {
        orders.save(order);
    }
}
