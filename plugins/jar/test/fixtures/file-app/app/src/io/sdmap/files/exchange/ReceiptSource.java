// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.files.exchange;

import java.io.File;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.integration.annotation.InboundChannelAdapter;
import org.springframework.integration.core.MessageSource;
import org.springframework.integration.file.FileReadingMessageSource;
import org.springframework.integration.file.filters.SimplePatternFileListFilter;

/** Polls the receipts folder and sends each file to the channel receipts. */
@Configuration
public class ReceiptSource {
    @Value("${exchange.receipts}")
    private String folder;

    @Bean
    @InboundChannelAdapter("receipts")
    public MessageSource<File> receipts() {
        FileReadingMessageSource source = new FileReadingMessageSource();
        source.setDirectory(new File(folder));
        source.setFilter(new SimplePatternFileListFilter("*.json"));
        return source;
    }
}
