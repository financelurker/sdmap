// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.messaging;

import org.apache.kafka.clients.consumer.ConsumerRecord;
import org.apache.kafka.common.TopicPartition;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.kafka.config.ConcurrentKafkaListenerContainerFactory;
import org.springframework.kafka.core.KafkaTemplate;
import org.springframework.kafka.core.ProducerFactory;
import org.springframework.kafka.listener.ContainerProperties;
import org.springframework.kafka.listener.DeadLetterPublishingRecoverer;
import org.springframework.kafka.listener.DefaultErrorHandler;
import org.springframework.kafka.listener.KafkaListenerErrorHandler;
import org.springframework.kafka.listener.KafkaMessageListenerContainer;
import org.springframework.kafka.listener.MessageListener;
import org.springframework.kafka.requestreply.ReplyingKafkaTemplate;

/** What happens to a record whose listener throws, and a container without annotations. */
@Configuration
public class FailureConfig {
    /** Sends to the topic of the record with the suffix of the library. */
    @Bean
    public ConcurrentKafkaListenerContainerFactory<String, String> deadLetterFactory(
            KafkaTemplate<String, String> auditTemplate) {
        ConcurrentKafkaListenerContainerFactory<String, String> factory =
                new ConcurrentKafkaListenerContainerFactory<>();
        factory.setCommonErrorHandler(
                new DefaultErrorHandler(new DeadLetterPublishingRecoverer(auditTemplate)));
        return factory;
    }

    /** Sends to a topic that the application chooses. */
    @Bean
    public ConcurrentKafkaListenerContainerFactory<String, String> failedFactory(
            KafkaTemplate<String, String> auditTemplate) {
        ConcurrentKafkaListenerContainerFactory<String, String> factory =
                new ConcurrentKafkaListenerContainerFactory<>();
        factory.setCommonErrorHandler(
                new DefaultErrorHandler(
                        new DeadLetterPublishingRecoverer(
                                auditTemplate,
                                (record, e) -> new TopicPartition(record.topic() + ".failed", 0))));
        return factory;
    }

    /** Runs code of the application. */
    @Bean
    public ConcurrentKafkaListenerContainerFactory<String, String> recoveringFactory() {
        ConcurrentKafkaListenerContainerFactory<String, String> factory =
                new ConcurrentKafkaListenerContainerFactory<>();
        factory.setCommonErrorHandler(new DefaultErrorHandler((record, e) -> recovered(record)));
        return factory;
    }

    void recovered(ConsumerRecord<?, ?> record) {}

    @Bean
    public KafkaListenerErrorHandler answering() {
        return (message, e) -> null;
    }

    @Bean
    public KafkaMessageListenerContainer<String, String> returnsContainer() {
        ContainerProperties properties = new ContainerProperties("returns", "exchanges");
        properties.setMessageListener(
                (MessageListener<String, String>) record -> recovered(record));
        return new KafkaMessageListenerContainer<>(properties);
    }

    @Bean
    public ReplyingKafkaTemplate<String, String, String> askingTemplate(
            ProducerFactory<String, String> factory) {
        ReplyingKafkaTemplate<String, String, String> template =
                new ReplyingKafkaTemplate<>(factory);
        template.setDefaultTopic("questions");
        return template;
    }
}
