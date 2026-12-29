// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.modules.core;

import java.util.concurrent.ExecutorService;

/** Starts what other modules give it. */
public final class Pool {
    private Pool() {}

    public static void later(ExecutorService pool, Runnable task) {
        pool.execute(task);
    }

    public static Runnable reminder() {
        return new Reminder();
    }
}
