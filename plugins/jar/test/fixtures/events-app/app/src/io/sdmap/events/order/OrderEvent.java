// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.events.order;

/** Something that happened to an order; a payload, not an ApplicationEvent. */
public abstract class OrderEvent {
    private final long id;

    protected OrderEvent(long id) {
        this.id = id;
    }

    public long getId() {
        return id;
    }
}
