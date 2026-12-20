// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.messaging;

import org.springframework.kafka.core.KafkaTemplate;
import org.springframework.stereotype.Service;

/** Sends on each template, by the name of its field. */
@Service
public class AuditPublisher {
    private final KafkaTemplate<String, String> auditTemplate;
    private final KafkaTemplate<String, String> isolatedTemplate;

    public AuditPublisher(
            KafkaTemplate<String, String> auditTemplate,
            KafkaTemplate<String, String> isolatedTemplate) {
        this.auditTemplate = auditTemplate;
        this.isolatedTemplate = isolatedTemplate;
    }

    public void audit(String entry) {
        auditTemplate.send("audit", entry);
    }

    public void isolated(String entry) {
        isolatedTemplate.send("isolated", entry);
    }
}
