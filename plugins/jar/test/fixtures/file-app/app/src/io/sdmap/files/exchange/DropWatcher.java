// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.files.exchange;

import java.io.IOException;
import java.nio.file.FileSystems;
import java.nio.file.Path;
import java.nio.file.StandardWatchEventKinds;
import java.nio.file.WatchService;
import org.springframework.stereotype.Service;

/** Watches a folder for new files. */
@Service
public class DropWatcher {
    public void watch() throws IOException, InterruptedException {
        WatchService watcher = FileSystems.getDefault().newWatchService();
        Path.of("/exchange/drops").register(watcher, StandardWatchEventKinds.ENTRY_CREATE);
        watcher.take();
    }
}
