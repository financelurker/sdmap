// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.sample.jobs;

import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Component;

/** Archives inactive owners every night. */
@Component
public class CleanupJob {
    @Autowired
    private Runnable cleanup;

    @Scheduled(cron = "0 0 3 * * *")
    public void run() {
        cleanup.run();
    }
}
