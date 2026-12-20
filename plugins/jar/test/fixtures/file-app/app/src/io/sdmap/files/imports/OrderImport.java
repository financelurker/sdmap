// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.files.imports;

import java.io.File;
import java.io.FileInputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.PrintWriter;
import java.io.RandomAccessFile;
import java.nio.file.DirectoryStream;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.Paths;
import java.util.List;
import java.util.stream.Stream;
import org.springframework.stereotype.Service;

/** Reads orders that other systems leave in folders, in the ways the JDK offers. */
@Service
public class OrderImport {
    public int scan() throws IOException {
        int n = 0;
        try (DirectoryStream<Path> files = Files.newDirectoryStream(Path.of("/in/orders"), "*.csv")) {
            for (Path ignored : files) {
                n++;
            }
        }
        return n;
    }

    public List<String> read(String name) throws IOException {
        return Files.readAllLines(Paths.get("/in/orders/" + name));
    }

    public InputStream legacy(String tenant) throws IOException {
        return new FileInputStream(new File("/in/" + tenant, "orders.csv"));
    }

    public File[] manual() {
        return new File("/in/manual").listFiles();
    }

    public long index() throws IOException {
        try (RandomAccessFile file = new RandomAccessFile("/var/lib/files/index.db", "rw")) {
            return file.length();
        }
    }

    public void backup(long id) throws IOException {
        Files.copy(Path.of("/in/orders/" + id + ".csv"), Path.of("/data/backup/" + id + ".csv"));
    }

    public long count() throws IOException {
        try (Stream<Path> paths = Files.walk(Path.of("data"))) {
            return paths.count();
        }
    }

    public void print(String text) {
        PrintWriter out = new PrintWriter(System.out);
        out.println(text);
        out.flush();
    }
}
