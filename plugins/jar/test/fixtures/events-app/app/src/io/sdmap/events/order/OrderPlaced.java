// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.events.order;

/** An order was placed. */
public class OrderPlaced extends OrderEvent {
    public OrderPlaced(long id) {
        super(id);
    }
}
