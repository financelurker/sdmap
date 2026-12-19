// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.sdm.messaging;

import java.util.Map;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.kafka.config.ConcurrentKafkaListenerContainerFactory;
import org.springframework.kafka.core.DefaultKafkaProducerFactory;
import org.springframework.kafka.core.KafkaTemplate;
import org.springframework.kafka.core.ProducerFactory;

/** Two templates and a listener container factory. */
@Configuration
public class KafkaConfig {
    /** On Boot's producer factory: its interceptors, then the signing one. */
    @Bean
    public KafkaTemplate<String, String> auditTemplate(ProducerFactory<String, String> factory) {
        KafkaTemplate<String, String> template = new KafkaTemplate<>(factory);
        template.setProducerInterceptor(new SigningProducerInterceptor());
        return template;
    }

    /** On a producer factory of its own: no interceptors. */
    @Bean
    public KafkaTemplate<String, String> isolatedTemplate() {
        return new KafkaTemplate<>(new DefaultKafkaProducerFactory<>(Map.of()));
    }

    @Bean
    public ConcurrentKafkaListenerContainerFactory<String, String> auditFactory() {
        ConcurrentKafkaListenerContainerFactory<String, String> factory =
                new ConcurrentKafkaListenerContainerFactory<>();
        factory.setRecordInterceptor(new AuditRecordInterceptor());
        return factory;
    }
}
