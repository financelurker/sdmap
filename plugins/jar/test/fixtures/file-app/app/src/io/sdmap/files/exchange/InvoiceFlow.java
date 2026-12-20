// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.files.exchange;

import java.io.File;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.integration.dsl.IntegrationFlow;
import org.springframework.integration.file.dsl.Files;

/** Starts InvoiceProcessor for each invoice file that arrives, with the Java DSL. */
@Configuration
public class InvoiceFlow {
    @Bean
    public IntegrationFlow invoices(InvoiceProcessor processor) {
        return IntegrationFlow.from(
                        Files.inboundAdapter(new File("/exchange/invoices")).patternFilter("*.xml"),
                        e -> e.autoStartup(true))
                .handle(processor::process)
                .get();
    }
}
