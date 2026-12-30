// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.springframework.kafka.listener;

import java.util.function.BiFunction;
import org.apache.kafka.clients.consumer.ConsumerRecord;
import org.apache.kafka.common.TopicPartition;
import org.springframework.kafka.core.KafkaTemplate;

public class DeadLetterPublishingRecoverer implements ConsumerRecordRecoverer {
    public DeadLetterPublishingRecoverer(KafkaTemplate<?, ?> template) {}

    public DeadLetterPublishingRecoverer(
            KafkaTemplate<?, ?> template,
            BiFunction<ConsumerRecord<?, ?>, Exception, TopicPartition> destination) {}

    public void accept(ConsumerRecord<?, ?> record, Exception failure) {}
}
