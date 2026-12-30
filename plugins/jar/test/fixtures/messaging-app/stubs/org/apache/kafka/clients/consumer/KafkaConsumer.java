// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.apache.kafka.clients.consumer;

import java.time.Duration;
import java.util.Collection;
import java.util.Map;
import org.apache.kafka.common.TopicPartition;

public class KafkaConsumer<K, V> implements Consumer<K, V> {
    public KafkaConsumer(Map<String, Object> configs) {}

    public void subscribe(Collection<String> topics) {}

    public void assign(Collection<TopicPartition> partitions) {}

    public ConsumerRecords<K, V> poll(Duration timeout) {
        return null;
    }

    public void close() {}
}
