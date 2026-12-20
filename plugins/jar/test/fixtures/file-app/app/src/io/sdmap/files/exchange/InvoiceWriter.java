// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.files.exchange;

import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import org.springframework.stereotype.Service;

/** Writes each invoice as a file into the exchange folder that InvoiceFlow polls. */
@Service
public class InvoiceWriter {
    public void write(long id, String xml) throws IOException {
        Files.writeString(Path.of("/exchange/invoices/" + id + ".xml"), xml);
    }
}
