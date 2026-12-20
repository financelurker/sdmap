// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.files.exchange;

import java.io.File;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Service;

/** Lists a folder on a schedule and handles the files in it. */
@Service
public class ManualPoller {
    @Scheduled(fixedRate = 60000)
    public int poll() {
        File[] files = new File("/exchange/manual").listFiles();
        return files == null ? 0 : files.length;
    }
}
