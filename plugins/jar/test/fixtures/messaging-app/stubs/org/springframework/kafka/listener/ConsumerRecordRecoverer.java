// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.springframework.kafka.listener;

import org.apache.kafka.clients.consumer.ConsumerRecord;

public interface ConsumerRecordRecoverer {
    void accept(ConsumerRecord<?, ?> record, Exception failure);
}
