// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.files.catalog;

import java.nio.file.Path;
import org.springframework.boot.context.properties.ConfigurationProperties;
import org.springframework.core.io.Resource;

/** Where the catalog is exported to, and its template. */
@ConfigurationProperties(prefix = "catalog")
public class CatalogProperties {
    private Path exportDir;
    private Resource template;

    public Path getExportDir() {
        return exportDir;
    }

    public void setExportDir(Path exportDir) {
        this.exportDir = exportDir;
    }

    public Resource getTemplate() {
        return template;
    }

    public void setTemplate(Resource template) {
        this.template = template;
    }
}
