// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.shop.label;

/** A service for any entity, by the repository that a class below it binds. */
public abstract class Labelling<T, R extends Labels<T>> {
    protected final R labels;

    protected Labelling(R labels) {
        this.labels = labels;
    }

    public T add(T entity) {
        return labels.save("added", entity);
    }

    public T change(T entity) {
        return labels.save(entity);
    }

    public void drop(Long id) {
        labels.deleteById(id);
    }
}
