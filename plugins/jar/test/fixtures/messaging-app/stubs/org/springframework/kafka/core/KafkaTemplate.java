// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.springframework.kafka.core;

import org.apache.kafka.clients.producer.ProducerInterceptor;

public class KafkaTemplate<K, V> {
    public KafkaTemplate(ProducerFactory<K, V> factory) {}

    public Object send(String topic, V data) {
        return null;
    }

    public void setProducerInterceptor(ProducerInterceptor<K, V> interceptor) {}
}
