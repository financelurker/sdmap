// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.clients;

import org.springframework.beans.factory.annotation.Qualifier;
import org.springframework.stereotype.Service;
import org.springframework.web.client.RestTemplate;

/** Charges through one client and records through another. */
@Service
public class PaymentService {
    private final RestTemplate paymentClient;

    @Qualifier("auditClient")
    private final RestTemplate audit;

    public PaymentService(RestTemplate paymentClient, @Qualifier("auditClient") RestTemplate audit) {
        this.paymentClient = paymentClient;
        this.audit = audit;
    }

    public String pay(String order) {
        String receipt = paymentClient.postForObject("http://payments/charges", order, String.class);
        audit.postForObject("http://audit/events", receipt, String.class);
        return receipt;
    }
}
