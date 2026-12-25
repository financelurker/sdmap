// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.messaging;

import org.springframework.amqp.rabbit.core.RabbitTemplate;
import org.springframework.kafka.core.KafkaTemplate;
import org.springframework.stereotype.Service;

/** Sends through helpers, so that the callers decide the topic and the queue. */
@Service
public class Notifier {
    private final KafkaTemplate<String, String> auditTemplate;
    private final RabbitTemplate rabbit;

    public Notifier(KafkaTemplate<String, String> auditTemplate, RabbitTemplate rabbit) {
        this.auditTemplate = auditTemplate;
        this.rabbit = rabbit;
    }

    public void paid(boolean late) {
        publish(late ? "reminders" : "receipts", "paid");
    }

    public void closed() {
        publish("closings", "closed");
        enqueue("archive");
    }

    private void publish(String topic, String message) {
        auditTemplate.send(topic, message);
    }

    private void enqueue(String queue) {
        rabbit.convertAndSend(queue, "message");
    }

    /** The topic comes from outside: a warning, and not the message as topic. */
    public void forward() {
        auditTemplate.send(System.getProperty("topic"), "message");
    }
}
