// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.apache.kafka.clients.consumer;

public abstract class ConsumerRecords<K, V> implements Iterable<ConsumerRecord<K, V>> {}
