// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.shop.shipping;

import org.springframework.kafka.annotation.KafkaListener;
import org.springframework.messaging.handler.annotation.SendTo;
import org.springframework.stereotype.Service;

/** Ships placed orders and announces the shipment. */
@Service
public class ShippingListener {
    @KafkaListener(topics = "${topics.orders}")
    @SendTo("shipments")
    public String onOrder(String event) {
        return "shipped: " + event;
    }
}
