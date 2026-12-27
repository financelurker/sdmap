// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.messaging;

import java.util.HashMap;
import java.util.Map;
import org.apache.kafka.clients.producer.ProducerRecord;
import org.springframework.kafka.core.KafkaTemplate;
import org.springframework.kafka.support.KafkaHeaders;
import org.springframework.messaging.Message;
import org.springframework.messaging.support.GenericMessage;
import org.springframework.messaging.support.MessageBuilder;
import org.springframework.stereotype.Service;

/** Sends messages and records that name their topic themselves. */
@Service
public class Envelopes {
    private final KafkaTemplate<String, String> auditTemplate;

    public Envelopes(KafkaTemplate<String, String> auditTemplate) {
        this.auditTemplate = auditTemplate;
    }

    /** The payload and the key are no topics. */
    public void header() {
        auditTemplate.send(
                MessageBuilder.withPayload("payload")
                        .setHeader(KafkaHeaders.KEY, "key")
                        .setHeader(KafkaHeaders.TOPIC, "by-header")
                        .build());
    }

    public void helper() {
        auditTemplate.send(message("by-helper"));
    }

    private Message<String> message(String topic) {
        return MessageBuilder.withPayload("payload").setHeader(KafkaHeaders.TOPIC, topic).build();
    }

    public void map(boolean late) {
        Map<String, Object> headers = new HashMap<>();
        headers.put(KafkaHeaders.TOPIC, late ? "by-map-late" : "by-map");
        auditTemplate.send(new GenericMessage<>("payload", headers));
    }

    public void record() {
        publish(new ProducerRecord<>("by-record", "payload"));
    }

    private void publish(ProducerRecord<String, String> record) {
        auditTemplate.send(record);
    }

    /** No topic: the default one of the template. */
    public void fallback() {
        auditTemplate.send(MessageBuilder.withPayload("payload").build());
    }

    /** The topic comes from outside: a warning, and not the payload as topic. */
    public void outside() {
        auditTemplate.send(new ProducerRecord<>(System.getProperty("topic"), "payload"));
    }
}
