// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.modules.core;

/** A task that other modules hand over. */
public class Reminder implements Runnable {
    @Override
    public void run() {
        System.out.println(Base.stamp("remember"));
    }
}
