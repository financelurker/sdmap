// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.files.exchange;

import java.io.File;
import org.springframework.integration.annotation.ServiceActivator;
import org.springframework.stereotype.Service;

/** Handles the receipt and refund files that the adapters send. */
@Service
public class ReceiptHandler {
    @ServiceActivator(inputChannel = "receipts")
    public void receipt(File file) {}

    @ServiceActivator(inputChannel = "refunds")
    public void refund(File file) {}
}
