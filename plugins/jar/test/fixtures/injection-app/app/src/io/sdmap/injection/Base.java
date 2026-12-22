// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.injection;

import org.springframework.beans.factory.annotation.Autowired;

/** Injection points of a class that is no bean itself. */
public abstract class Base {
    @Autowired
    protected Notifier inherited;

    private final Store store;

    protected Base(Store store) {
        this.store = store;
    }

    protected Store getStore() {
        return store;
    }

    void flush() {
        store.save();
    }
}
