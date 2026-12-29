// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.cb;

import jakarta.persistence.EntityManager;

/** A store for any entity: its subclasses say which. */
public abstract class Store<T> {
    private final Class<T> type;
    private final EntityManager entities;

    protected Store(Class<T> type, EntityManager entities) {
        this.type = type;
        this.entities = entities;
    }

    public void clear() {
        entities.createQuery(entities.getCriteriaBuilder().createCriteriaDelete(type))
                .executeUpdate();
    }
}
