// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.springframework.kafka.core;

import java.util.Map;

public class DefaultKafkaProducerFactory<K, V> implements ProducerFactory<K, V> {
    public DefaultKafkaProducerFactory(Map<String, Object> configs) {}
}
