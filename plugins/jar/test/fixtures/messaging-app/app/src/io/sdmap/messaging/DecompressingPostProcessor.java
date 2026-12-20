// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.messaging;

import org.springframework.amqp.core.Message;
import org.springframework.amqp.core.MessagePostProcessor;

public class DecompressingPostProcessor implements MessagePostProcessor {
    @Override
    public Message postProcessMessage(Message message) {
        return message;
    }
}
