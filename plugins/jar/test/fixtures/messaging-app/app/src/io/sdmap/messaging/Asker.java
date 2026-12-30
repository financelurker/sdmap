// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.messaging;

import org.apache.kafka.clients.producer.ProducerRecord;
import org.springframework.kafka.requestreply.ReplyingKafkaTemplate;
import org.springframework.stereotype.Service;

/** Sends with a template that waits for a reply, and to its default topic. */
@Service
public class Asker {
    private final ReplyingKafkaTemplate<String, String, String> askingTemplate;

    public Asker(ReplyingKafkaTemplate<String, String, String> askingTemplate) {
        this.askingTemplate = askingTemplate;
    }

    public void ask() {
        askingTemplate.sendAndReceive(new ProducerRecord<>("questions", "why?"));
    }

    public void askAgain() {
        askingTemplate.sendDefault("why?");
    }
}
