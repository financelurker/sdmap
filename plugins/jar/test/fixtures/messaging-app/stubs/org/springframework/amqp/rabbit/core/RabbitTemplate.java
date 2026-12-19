// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.springframework.amqp.rabbit.core;

import org.springframework.amqp.core.MessagePostProcessor;

/** Placeholder with the real name and method names. */
public class RabbitTemplate {
    public void convertAndSend(Object message) {}

    public void convertAndSend(String routingKey, Object message) {}

    public void convertAndSend(String exchange, String routingKey, Object message) {}

    public void setBeforePublishPostProcessors(MessagePostProcessor... processors) {}
}
