// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.springframework.kafka.listener;

import org.springframework.messaging.Message;

public interface KafkaListenerErrorHandler {
    Object handleError(Message<?> message, Exception failure);
}
