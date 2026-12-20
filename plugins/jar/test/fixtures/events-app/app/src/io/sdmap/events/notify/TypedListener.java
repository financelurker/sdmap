// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.events.notify;

import io.sdmap.events.order.OrderShipped;
import org.springframework.context.ApplicationEvent;
import org.springframework.context.event.GenericApplicationListener;
import org.springframework.core.ResolvableType;
import org.springframework.stereotype.Component;

/** Decides by the resolvable type: shipped orders. */
@Component
public class TypedListener implements GenericApplicationListener {
    @Override
    public boolean supportsEventType(ResolvableType eventType) {
        return eventType.isAssignableFrom(OrderShipped.class);
    }

    @Override
    public void onApplicationEvent(ApplicationEvent event) {}
}
