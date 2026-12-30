// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.apache.kafka.clients.producer;

import java.util.Properties;

public class KafkaProducer<K, V> {
    public KafkaProducer(Properties properties) {}

    public Object send(ProducerRecord<K, V> record) {
        return null;
    }
}
