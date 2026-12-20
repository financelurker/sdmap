// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.messaging;

import org.springframework.amqp.rabbit.annotation.RabbitListener;
import org.springframework.kafka.annotation.KafkaListener;
import org.springframework.stereotype.Service;

@Service
public class Listeners {
    @KafkaListener(topics = "audit", containerFactory = "auditFactory")
    public void onAudit(String entry) {}

    /** On Boot's factory, which applies the RecordInterceptor bean. */
    @KafkaListener(topics = "orders")
    public void onOrder(String order) {}

    @RabbitListener(queues = "shipments")
    public void onShipment(String shipment) {}
}
