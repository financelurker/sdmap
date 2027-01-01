// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.springframework.kafka.listener.adapter;

import org.apache.kafka.clients.consumer.ConsumerRecord;

public interface RecordFilterStrategy<K, V> {
    boolean filter(ConsumerRecord<K, V> record);
}
