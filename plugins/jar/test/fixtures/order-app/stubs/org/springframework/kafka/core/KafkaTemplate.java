// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.springframework.kafka.core;

/** Placeholder with the real name and method names. */
public class KafkaTemplate<K, V> {
    public Object send(String topic, V data) {
        return null;
    }

    public Object send(String topic, K key, V data) {
        return null;
    }

    public Object sendDefault(V data) {
        return null;
    }
}
