// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.cb.base;

import jakarta.persistence.EntityManager;
import jakarta.persistence.Query;

/** A base class of repositories whose methods create statements. */
public class Base<T> {
    private final Class<T> type;
    private final EntityManager entities;
    private boolean on;

    public Base(Class<T> type, EntityManager entities) {
        this.type = type;
        this.entities = entities;
    }

    public void named() {
        entities.createNamedQuery("Order.close").executeUpdate();
    }

    public void criteria() {
        entities.createQuery(entities.getCriteriaBuilder().createCriteriaDelete(type))
                .executeUpdate();
    }

    public void executedIfOn() {
        Query query = entities.createQuery("delete from " + type.getSimpleName());
        if (on) {
            query.executeUpdate();
        }
    }

    public void neverExecuted() {
        entities.createQuery("delete from " + type.getSimpleName());
    }
}
