// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.springframework.messaging.support;

import org.springframework.messaging.Message;

public final class MessageBuilder<T> {
    public static <T> MessageBuilder<T> withPayload(T payload) {
        return new MessageBuilder<>();
    }

    public MessageBuilder<T> setHeader(String name, Object value) {
        return this;
    }

    public Message<T> build() {
        return null;
    }
}
