// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.springframework.kafka.config;

import org.springframework.kafka.listener.CommonErrorHandler;
import org.springframework.kafka.listener.RecordInterceptor;

public class ConcurrentKafkaListenerContainerFactory<K, V> {
    public void setRecordInterceptor(RecordInterceptor<K, V> interceptor) {}

    public void setCommonErrorHandler(CommonErrorHandler handler) {}
}
