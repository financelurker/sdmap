// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.springframework.kafka.core;

import org.apache.kafka.clients.producer.ProducerInterceptor;
import org.apache.kafka.clients.producer.ProducerRecord;
import org.springframework.messaging.Message;

public class KafkaTemplate<K, V> {
    public KafkaTemplate(ProducerFactory<K, V> factory) {}

    public Object send(String topic, V data) {
        return null;
    }

    public Object sendDefault(V data) {
        return null;
    }

    public void setDefaultTopic(String topic) {}

    public Object send(ProducerRecord<K, V> record) {
        return null;
    }

    public Object send(Message<?> message) {
        return null;
    }

    public void setProducerInterceptor(ProducerInterceptor<K, V> interceptor) {}
}
