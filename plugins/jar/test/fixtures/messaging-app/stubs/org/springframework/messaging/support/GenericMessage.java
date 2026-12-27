// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.springframework.messaging.support;

import java.util.Map;
import org.springframework.messaging.Message;

public class GenericMessage<T> implements Message<T> {
    public GenericMessage(T payload, Map<String, Object> headers) {}
}
