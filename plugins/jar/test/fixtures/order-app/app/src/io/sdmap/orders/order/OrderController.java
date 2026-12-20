// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.orders.order;

import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

/** Orders over HTTP. */
@RestController
@RequestMapping("/orders")
public class OrderController {
    private final AuditLog audit;
    private final OrderService service;

    public OrderController(AuditLog audit, OrderService service) {
        this.audit = audit;
        this.service = service;
    }

    @PostMapping
    public String place(String request) {
        audit.record(request);
        if (request.isEmpty()) {
            return "rejected";
        }
        return service.place(request) ? "placed" : "failed";
    }
}
