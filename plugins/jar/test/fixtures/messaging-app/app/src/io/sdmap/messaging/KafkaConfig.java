// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.messaging;

import java.util.HashMap;
import java.util.Map;
import org.apache.kafka.clients.producer.ProducerConfig;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.kafka.config.ConcurrentKafkaListenerContainerFactory;
import org.springframework.kafka.core.DefaultKafkaProducerFactory;
import org.springframework.kafka.core.KafkaTemplate;
import org.springframework.kafka.core.ProducerFactory;

/** A producer factory, two templates and a listener container factory. */
@Configuration
public class KafkaConfig {
    /** Replaces Boot's producer factory, so its interceptors apply instead. */
    @Bean
    public ProducerFactory<String, String> producerFactory() {
        Map<String, Object> configs = new HashMap<>();
        configs.put(
                ProducerConfig.INTERCEPTOR_CLASSES_CONFIG,
                "io.sdmap.messaging.TracingProducerInterceptor");
        return new DefaultKafkaProducerFactory<>(configs);
    }

    /** The signing interceptor, then those of the producer factory. */
    @Bean
    public KafkaTemplate<String, String> auditTemplate(ProducerFactory<String, String> factory) {
        KafkaTemplate<String, String> template = new KafkaTemplate<>(factory);
        template.setProducerInterceptor(new SigningProducerInterceptor());
        return template;
    }

    /** On a producer factory of its own, with the metrics interceptor. */
    @Bean
    public KafkaTemplate<String, String> isolatedTemplate() {
        Map<String, Object> configs = new HashMap<>();
        configs.put(
                ProducerConfig.INTERCEPTOR_CLASSES_CONFIG,
                MetricsProducerInterceptor.class.getName());
        return new KafkaTemplate<>(new DefaultKafkaProducerFactory<>(configs));
    }

    @Bean
    public ConcurrentKafkaListenerContainerFactory<String, String> auditFactory() {
        ConcurrentKafkaListenerContainerFactory<String, String> factory =
                new ConcurrentKafkaListenerContainerFactory<>();
        factory.setRecordInterceptor(new AuditRecordInterceptor());
        return factory;
    }
}
