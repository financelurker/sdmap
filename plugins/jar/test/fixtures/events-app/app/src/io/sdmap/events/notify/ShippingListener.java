// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.events.notify;

import io.sdmap.events.order.OrderShipped;
import org.springframework.context.ApplicationListener;
import org.springframework.stereotype.Component;

/** Listens to shipped orders through the ApplicationListener interface. */
@Component
public class ShippingListener implements ApplicationListener<OrderShipped> {
    @Override
    public void onApplicationEvent(OrderShipped event) {
        track(event);
    }

    private void track(OrderShipped event) {}
}
