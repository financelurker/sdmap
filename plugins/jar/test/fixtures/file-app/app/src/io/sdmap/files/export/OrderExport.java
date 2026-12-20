// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.files.export;

import java.io.FileWriter;
import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.List;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.stereotype.Service;

/** Writes orders into a configured folder, a daily report, and moves old files away. */
@Service
public class OrderExport {
    @Value("${export.dir:/out/orders}")
    private String dir;

    public void export(long id, List<String> lines) throws IOException {
        Files.write(Path.of(dir, id + ".csv"), lines);
    }

    public void report(String text) throws IOException {
        try (FileWriter writer = new FileWriter("/var/reports/daily.txt")) {
            writer.write(text);
        }
    }

    public void archiveAll(String name) throws IOException {
        archive(Path.of("/data/export/orders", name));
    }

    private void archive(Path file) throws IOException {
        Files.move(file, Path.of("/data/archive").resolve(file.getFileName()));
    }

    public void discard(Path any) throws IOException {
        Files.delete(any);
    }
}
