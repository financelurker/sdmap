// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.shop.order;

import org.springframework.beans.factory.annotation.Value;
import org.springframework.kafka.core.KafkaTemplate;
import org.springframework.stereotype.Service;

/** Publishes order events to Kafka. */
@Service
public class OrderEvents {
    private final KafkaTemplate<String, String> kafka;
    private final String topic;

    public OrderEvents(KafkaTemplate<String, String> kafka, @Value("${topics.orders}") String topic) {
        this.kafka = kafka;
        this.topic = topic;
    }

    public void placed(long id) {
        kafka.send(topic, "placed " + id);
    }

    public void audited(long id) {
        kafka.send("order-audit", Long.toString(id), "audited");
    }

    public void fallback(String text) {
        kafka.sendDefault(text);
    }
}
