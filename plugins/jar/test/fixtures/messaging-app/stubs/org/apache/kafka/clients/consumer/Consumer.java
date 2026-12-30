// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.apache.kafka.clients.consumer;

import java.io.Closeable;
import java.time.Duration;
import java.util.Collection;
import org.apache.kafka.common.TopicPartition;

public interface Consumer<K, V> extends Closeable {
    void subscribe(Collection<String> topics);

    void assign(Collection<TopicPartition> partitions);

    ConsumerRecords<K, V> poll(Duration timeout);
}
