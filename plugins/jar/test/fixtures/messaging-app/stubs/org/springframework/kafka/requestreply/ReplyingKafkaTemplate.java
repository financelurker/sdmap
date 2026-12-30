// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.springframework.kafka.requestreply;

import org.apache.kafka.clients.producer.ProducerRecord;
import org.springframework.kafka.core.KafkaTemplate;
import org.springframework.kafka.core.ProducerFactory;

public class ReplyingKafkaTemplate<K, V, R> extends KafkaTemplate<K, V> {
    public ReplyingKafkaTemplate(ProducerFactory<K, V> factory) {
        super(factory);
    }

    public Object sendAndReceive(ProducerRecord<K, V> record) {
        return null;
    }
}
