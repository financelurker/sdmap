// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.shop.label;

import java.util.Optional;

/** Wraps a repository. It implements the base interface, but is no fragment of it. */
public class LoggedLabels<T> implements Labels<T> {
    private final Labels<T> labels;

    public LoggedLabels(Labels<T> labels) {
        this.labels = labels;
    }

    @Override
    public T save(String reason, T entity) {
        return labels.save(reason, entity);
    }

    @Override
    public <S extends T> S save(S entity) {
        return labels.save(entity);
    }

    @Override
    public Optional<T> findById(Long id) {
        return labels.findById(id);
    }

    @Override
    public Iterable<T> findAll() {
        return labels.findAll();
    }

    @Override
    public long count() {
        return labels.count();
    }

    @Override
    public void deleteById(Long id) {
        labels.deleteById(id);
    }

    @Override
    public void flush() {
        labels.flush();
    }
}
