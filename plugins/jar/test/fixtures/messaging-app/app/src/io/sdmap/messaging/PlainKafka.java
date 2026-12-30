// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.messaging;

import java.time.Duration;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.Properties;
import org.apache.kafka.clients.consumer.Consumer;
import org.apache.kafka.clients.consumer.ConsumerRecord;
import org.apache.kafka.clients.consumer.ConsumerRecords;
import org.apache.kafka.clients.consumer.KafkaConsumer;
import org.apache.kafka.clients.producer.KafkaProducer;
import org.apache.kafka.clients.producer.ProducerRecord;
import org.apache.kafka.common.TopicPartition;

/** Kafka's own clients, without Spring. */
public class PlainKafka {
    static class Sender {
        private final KafkaProducer<String, String> producer;

        Sender() {
            Properties properties = new Properties();
            properties.put("bootstrap.servers", "Meters-2:9092,meters-1:9092");
            producer = new KafkaProducer<>(properties);
        }

        void measured(String value) {
            send("readings", value);
        }

        void send(String topic, String value) {
            producer.send(new ProducerRecord<>(topic, value));
        }

        /** The topic comes from outside: a warning. */
        void forward(String value) {
            producer.send(new ProducerRecord<>(System.getProperty("topic"), value));
        }
    }

    static class Reader implements Runnable {
        private final Consumer<String, String> consumer;

        Reader() {
            Map<String, Object> configs = new HashMap<>();
            configs.put("bootstrap.servers", "meters-1:9092,meters-2:9092");
            consumer = new KafkaConsumer<>(configs);
        }

        public void run() {
            prepare();
            consumer.subscribe(List.of("readings"));
            while (true) {
                for (ConsumerRecord<String, String> record : next()) {
                    store(record);
                }
            }
        }

        private ConsumerRecords<String, String> next() {
            return consumer.poll(Duration.ofSeconds(1));
        }

        void prepare() {}

        void store(ConsumerRecord<String, String> record) {}
    }

    /** Its consumer comes from elsewhere, and names a partition. */
    static class Replayer {
        private final Consumer<String, String> consumer;

        Replayer(Consumer<String, String> consumer) {
            this.consumer = consumer;
        }

        void replay() {
            consumer.assign(List.of(new TopicPartition("history", 0)));
            consumer.poll(Duration.ZERO).forEach(this::again);
        }

        void again(ConsumerRecord<String, String> record) {}
    }
}
