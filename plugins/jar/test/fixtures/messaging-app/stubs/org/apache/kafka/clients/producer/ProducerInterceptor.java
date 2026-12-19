// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.apache.kafka.clients.producer;

public interface ProducerInterceptor<K, V> {
    ProducerRecord<K, V> onSend(ProducerRecord<K, V> record);
}
