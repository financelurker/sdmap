// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.modules.web;

import io.sdmap.modules.core.Pool;
import io.sdmap.modules.core.Reminder;
import io.sdmap.modules.core.Step;
import java.util.concurrent.ExecutorService;

/** Hands tasks of this and of another module to threads. */
public class Mails {
    private final Reminder reminder = new Reminder();

    public void started() throws InterruptedException {
        Mail mail = new Mail();
        mail.start();
        mail.join();
    }

    public void passed(ExecutorService pool) {
        Pool.later(pool, new Mail());
    }

    public void made(ExecutorService pool) {
        pool.execute(Pool.reminder());
    }

    public void kept(ExecutorService pool) {
        pool.execute(reminder);
    }

    static class Mail extends Step {
        @Override
        protected void step() {
            System.out.println("sent");
        }
    }
}
