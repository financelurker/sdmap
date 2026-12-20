// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.files.export;

import com.google.common.io.Files;
import java.io.File;
import java.io.OutputStream;
import java.nio.charset.StandardCharsets;
import java.util.List;
import org.apache.commons.io.FileUtils;
import org.springframework.stereotype.Service;

/** Reads and writes files through Apache Commons IO and Guava. */
@Service
public class LibraryExport {
    public void invoice(long id, String text) {
        FileUtils.writeStringToFile(
                FileUtils.getFile("/data", "invoices", id + ".txt"), text, StandardCharsets.UTF_8);
    }

    public List<String> rates() {
        return FileUtils.readLines(new File("/etc/shop/rates.csv"), StandardCharsets.UTF_8);
    }

    public void publish(String name) {
        FileUtils.copyFileToDirectory(
                FileUtils.getFile(new File("/data/invoices"), name), new File("/out/invoices"));
    }

    public void cleanup() {
        FileUtils.deleteQuietly(new File("/tmp/export"));
    }

    public void snapshot(byte[] data, long id) {
        Files.write(data, new File("/data/snapshots/" + id + ".bin"));
    }

    public byte[] latest() {
        return Files.toByteArray(new File("/data/snapshots/latest.bin"));
    }

    public void stream(OutputStream out) {
        Files.copy(new File("/data/snapshots/latest.bin"), out);
    }
}
