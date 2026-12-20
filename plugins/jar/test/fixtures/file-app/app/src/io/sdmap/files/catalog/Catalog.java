// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.files.catalog;

import java.io.IOException;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.core.io.ClassPathResource;
import org.springframework.core.io.Resource;
import org.springframework.core.io.ResourceLoader;
import org.springframework.core.io.support.ResourcePatternResolver;
import org.springframework.stereotype.Service;

/** Reads resources in the classpath and files through Spring's Resource and the JDK. */
@Service
public class Catalog {
    @Value("classpath:rates/eur.csv")
    private Resource euro;

    private final ResourceLoader loader;
    private final ResourcePatternResolver resolver;

    public Catalog(ResourceLoader loader, ResourcePatternResolver resolver) {
        this.loader = loader;
        this.resolver = resolver;
    }

    public InputStream euroRates() throws IOException {
        return euro.getInputStream();
    }

    public String dollarRates() throws IOException {
        return new ClassPathResource("rates/usd.csv").getContentAsString(StandardCharsets.UTF_8);
    }

    public Resource[] allRates() throws IOException {
        return resolver.getResources("classpath*:rates/*.csv");
    }

    public InputStream overrides() throws IOException {
        return loader.getResource("file:/etc/catalog/overrides.json").getInputStream();
    }

    public String localOverrides() throws IOException {
        return Files.readString(Path.of("/etc/catalog/overrides.json"));
    }

    public InputStream remote() throws IOException {
        return loader.getResource("https://example.org/catalog.json").getInputStream();
    }

    public InputStream defaults() {
        return getClass().getResourceAsStream("defaults.properties");
    }

    public InputStream banner() {
        return Catalog.class.getClassLoader().getResourceAsStream("banner.txt");
    }

    public InputStream any(Resource resource) throws IOException {
        return resource.getInputStream();
    }
}
