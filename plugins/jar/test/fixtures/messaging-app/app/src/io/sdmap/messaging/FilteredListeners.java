// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.messaging;

import org.apache.kafka.clients.consumer.Consumer;
import org.apache.kafka.clients.consumer.ConsumerRecord;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.kafka.annotation.KafkaListener;
import org.springframework.kafka.config.ConcurrentKafkaListenerContainerFactory;
import org.springframework.kafka.listener.RecordInterceptor;
import org.springframework.kafka.listener.adapter.RecordFilterStrategy;
import org.springframework.stereotype.Service;

/** Listeners that do not get each record. */
@Service
public class FilteredListeners {
    @KafkaListener(topics = "samples", filter = "drafts")
    public void onSample(String sample) {}

    @KafkaListener(topics = "readings", containerFactory = "filteringFactory")
    public void onReading(String reading) {}

    /** The filter of the annotation counts, not that of the factory. */
    @KafkaListener(topics = "signals", containerFactory = "filteringFactory", filter = "drafts")
    public void onSignal(String signal) {}

    @KafkaListener(topics = "pulses", containerFactory = "droppingFactory")
    public void onPulse(String pulse) {}
}

@Configuration
class FilterConfig {
    @Bean
    RecordFilterStrategy<String, String> drafts() {
        return record -> record.topic().isEmpty();
    }

    @Bean
    ConcurrentKafkaListenerContainerFactory<String, String> filteringFactory() {
        ConcurrentKafkaListenerContainerFactory<String, String> factory =
                new ConcurrentKafkaListenerContainerFactory<>();
        factory.setRecordFilterStrategy(record -> true);
        return factory;
    }

    @Bean
    ConcurrentKafkaListenerContainerFactory<String, String> droppingFactory() {
        ConcurrentKafkaListenerContainerFactory<String, String> factory =
                new ConcurrentKafkaListenerContainerFactory<>();
        factory.setRecordInterceptor(new Dropping());
        return factory;
    }

    static class Dropping implements RecordInterceptor<String, String> {
        @Override
        public ConsumerRecord<String, String> intercept(
                ConsumerRecord<String, String> record, Consumer<String, String> consumer) {
            return record.topic().isEmpty() ? null : record;
        }
    }
}
