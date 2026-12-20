// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.messaging;

import org.springframework.amqp.rabbit.core.RabbitTemplate;
import org.springframework.stereotype.Service;

/** Sends shipments over RabbitMQ: two through the default exchange, one to another exchange. */
@Service
public class ShipmentService {
    private final RabbitTemplate rabbit;

    public ShipmentService(RabbitTemplate rabbit) {
        this.rabbit = rabbit;
    }

    public void ship(String shipment) {
        rabbit.convertAndSend("shipments", shipment);
    }

    public void shipNamed(String shipment) {
        rabbit.convertAndSend("", "shipments", shipment);
    }

    public void announce(String shipment) {
        rabbit.convertAndSend("events", "shipment.sent", shipment);
    }
}
