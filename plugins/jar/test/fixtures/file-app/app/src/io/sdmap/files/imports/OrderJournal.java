// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.files.imports;

import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.channels.FileChannel;
import java.nio.channels.SeekableByteChannel;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardOpenOption;
import java.util.stream.Stream;
import java.util.zip.ZipFile;
import org.springframework.stereotype.Service;

/** Reads and writes files through channels, archives and searches. */
@Service
public class OrderJournal {
    public void append(byte[] entry) throws IOException {
        try (FileChannel channel =
                FileChannel.open(
                        Path.of("/var/lib/files/journal.log"),
                        StandardOpenOption.APPEND,
                        StandardOpenOption.CREATE)) {
            channel.write(ByteBuffer.wrap(entry));
        }
    }

    public long batch() throws IOException {
        try (FileChannel channel = FileChannel.open(Path.of("/in/batches/today.bin"))) {
            return channel.size();
        }
    }

    public long peek(String name) throws IOException {
        try (SeekableByteChannel channel =
                Files.newByteChannel(Path.of("/in/orders/" + name), StandardOpenOption.READ)) {
            return channel.size();
        }
    }

    public int entries(String name) throws IOException {
        try (ZipFile zip = new ZipFile("/in/archives/" + name + ".zip")) {
            return zip.size();
        }
    }

    public long inbox() throws IOException {
        try (Stream<Path> found = Files.find(Path.of("/in/inbox"), 1, (path, attributes) -> true)) {
            return found.count();
        }
    }
}
