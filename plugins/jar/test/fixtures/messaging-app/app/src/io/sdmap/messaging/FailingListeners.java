// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.messaging;

import org.springframework.kafka.annotation.DltHandler;
import org.springframework.kafka.annotation.KafkaListener;
import org.springframework.kafka.annotation.RetryableTopic;
import org.springframework.stereotype.Service;

/** One listener for each way in which a record that fails goes on. */
@Service
public class FailingListeners {
    @KafkaListener(topics = "invoices", containerFactory = "deadLetterFactory")
    public void onInvoice(String invoice) {}

    @KafkaListener(topics = "invoices-dlt")
    public void onDeadInvoice(String invoice) {}

    @KafkaListener(topics = "payments", containerFactory = "failedFactory")
    public void onPayment(String payment) {}

    @KafkaListener(topics = "refunds", containerFactory = "recoveringFactory")
    public void onRefund(String refund) {}

    @KafkaListener(topics = "questions", errorHandler = "answering")
    public void onQuestion(String question) {}
}

/** The retry topics of Spring lead to the method for dead letters. */
@Service
class RetriedListener {
    @RetryableTopic
    @KafkaListener(topics = "parcels")
    void onParcel(String parcel) {}

    @DltHandler
    void onDeadParcel(String parcel) {}
}
