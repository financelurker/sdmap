// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.addresses;

import java.io.File;
import java.io.IOException;
import java.net.URI;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.Paths;
import org.springframework.web.util.UriComponentsBuilder;

/** Methods that assemble paths and URIs in the shapes SdmapJavaArchive.Addresses reads. */
public class Exporter {
    private final Path dir;
    private String prefix;

    public Exporter(Path dir) {
        this.dir = dir;
    }

    public void concat(long id) throws IOException {
        Files.writeString(Path.of("/out/orders/" + id + ".csv"), "x");
    }

    public void builder(long id) throws IOException {
        Files.writeString(Path.of(new StringBuilder("/out/orders/").append(id).append(".csv").toString()), "x");
    }

    public void format(String id) throws IOException {
        Files.readAllLines(Paths.get(String.format("/in/%s/orders_%d.csv", id, 7)));
    }

    public void parts(String tenant, String name) throws IOException {
        Files.readAllLines(Path.of("/data", tenant, "orders", name));
    }

    public void resolve(String name) throws IOException {
        Files.delete(dir.resolve("archive").resolve(name + ".csv"));
    }

    public boolean file(String name) {
        return Files.exists(new File(new File("/tmp/export"), name + ".txt").toPath());
    }

    public void parameter(Path target) throws IOException {
        Files.writeString(target, "x");
    }

    public void caller(long id) throws IOException {
        parameter(Path.of("/out/orders", id + ".csv"));
    }

    public void local(long id) throws IOException {
        String p = "/out/" + id;
        Path path = Path.of(p, "data.json");
        Files.writeString(path, "x");
    }

    public void field(long id) {
        use(prefix + "/orders/" + id);
    }

    public void uri(long id) {
        use(URI.create("http://shop/orders/" + id));
    }

    public void uriBuilder(long id) {
        use(UriComponentsBuilder.fromPath("/orders").pathSegment(String.valueOf(id), "items").toUriString());
    }

    public void unknown(String any) {
        use(any.toLowerCase());
    }

    static void use(Object value) {}
}
