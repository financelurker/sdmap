// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.events.order;

import org.springframework.context.ApplicationEvent;

/** An order was shipped; an ApplicationEvent. */
public class OrderShipped extends ApplicationEvent {
    public OrderShipped(Object source) {
        super(source);
    }
}
