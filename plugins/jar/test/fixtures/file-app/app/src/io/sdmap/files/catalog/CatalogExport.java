// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.files.catalog;

import java.io.IOException;
import java.io.OutputStream;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import org.springframework.core.io.FileSystemResource;
import org.springframework.stereotype.Service;

/** Writes the catalog where its properties say, and archives it. */
@Service
public class CatalogExport {
    private final CatalogProperties properties;

    public CatalogExport(CatalogProperties properties) {
        this.properties = properties;
    }

    public void export(String json) throws IOException {
        Files.writeString(properties.getExportDir().resolve("catalog.json"), json);
    }

    public String template() throws IOException {
        return properties.getTemplate().getContentAsString(StandardCharsets.UTF_8);
    }

    public void archive(byte[] data) throws IOException {
        try (OutputStream out = new FileSystemResource("/data/catalog/archive.zip").getOutputStream()) {
            out.write(data);
        }
    }
}
