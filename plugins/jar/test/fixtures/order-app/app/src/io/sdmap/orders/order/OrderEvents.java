// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.orders.order;

import org.springframework.kafka.core.KafkaTemplate;
import org.springframework.stereotype.Service;

/** Order events on Kafka. */
@Service
public class OrderEvents {
    private final KafkaTemplate<String, String> kafka;

    public OrderEvents(KafkaTemplate<String, String> kafka) {
        this.kafka = kafka;
    }

    public void placed(String order) {
        kafka.send("orders.placed", order);
    }

    public void rejected(String order) {
        kafka.send("orders.rejected", order);
    }
}
