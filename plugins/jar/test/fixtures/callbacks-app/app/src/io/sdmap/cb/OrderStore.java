// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.cb;

import jakarta.persistence.EntityManager;
import org.springframework.stereotype.Service;

/** The store of orders. */
@Service
public class OrderStore extends Store<Order> {
    public OrderStore(EntityManager entities) {
        super(Order.class, entities);
    }
}
