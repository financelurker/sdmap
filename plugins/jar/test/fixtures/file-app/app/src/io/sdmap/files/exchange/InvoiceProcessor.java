// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.files.exchange;

import java.io.File;
import org.springframework.stereotype.Service;

/** Processes the invoice files that arrive. */
@Service
public class InvoiceProcessor {
    public Object process(File invoice, Object headers) {
        return invoice.getName();
    }
}
