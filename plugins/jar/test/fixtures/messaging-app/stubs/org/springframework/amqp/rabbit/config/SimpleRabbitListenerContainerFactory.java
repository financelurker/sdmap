// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.springframework.amqp.rabbit.config;

import org.springframework.amqp.core.MessagePostProcessor;

public class SimpleRabbitListenerContainerFactory {
    public void setAfterReceivePostProcessors(MessagePostProcessor... processors) {}
}
