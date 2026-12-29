// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.messaging;

import org.springframework.context.annotation.Profile;
import org.springframework.kafka.core.KafkaTemplate;
import org.springframework.stereotype.Service;

/** One of two beans of HandedTopic, which all use the topic. */
@Service
@Profile("one")
public class HandedTopicOne implements HandedTopic {
  private final KafkaTemplate<String, String> auditTemplate;

  public HandedTopicOne(KafkaTemplate<String, String> auditTemplate) {
    this.auditTemplate = auditTemplate;
  }

  @Override
  public void use(String topic) {
    auditTemplate.send(topic, "a");
  }
}
