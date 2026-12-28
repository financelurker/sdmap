// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.messaging;

import org.apache.kafka.clients.producer.ProducerRecord;
import org.springframework.kafka.core.KafkaTemplate;
import org.springframework.stereotype.Service;

/** Hands a topic on to methods of its own, which may not use it. */
@Service
public class HandedMessages {
  private final KafkaTemplate<String, String> auditTemplate;
  private final KafkaTemplate<String, String> isolatedTemplate;
  private final HandedTopic beans;
  private boolean on;

  public HandedMessages(
      KafkaTemplate<String, String> auditTemplate,
      KafkaTemplate<String, String> isolatedTemplate,
      HandedTopic beans) {
    this.auditTemplate = auditTemplate;
    this.isolatedTemplate = isolatedTemplate;
    this.beans = beans;
  }

  public void sure() throws Exception {
    surely("handed-sure");
  }

  public void possible() throws Exception {
    perhaps("handed-possible");
  }

  public void both() throws Exception {
    either("handed-both");
  }

  public void clients() {
    onOneOf("handed-clients");
  }

  public void beans() {
    beans.use("handed-beans");
  }

  public void caught() {
    tried("handed-caught");
  }

  private void surely(String topic) throws Exception {
    auditTemplate.send(topic, "a");
  }

  private void perhaps(String topic) throws Exception {
    if (on) {
      auditTemplate.send(topic, "a");
    }
  }

  private void either(String topic) throws Exception {
    if (on) {
      auditTemplate.send(topic, "a");
    } else {
      auditTemplate.send(new ProducerRecord<>(topic, "a"));
    }
  }

  private void onOneOf(String topic) {
    if (on) {
      auditTemplate.send(topic, "a");
    } else {
      isolatedTemplate.send(topic, "a");
    }
  }

  private void tried(String topic) {
    try {
      check();
      auditTemplate.send(topic, "a");
    } catch (Exception e) {
      on = false;
    }
  }

  private void check() throws Exception {
    if (!on) throw new Exception();
  }
}
