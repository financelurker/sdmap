// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.modules.core;

/** A thread whose work the classes of other modules give. */
public abstract class Step extends Thread {
    @Override
    public void run() {
        step();
    }

    protected abstract void step();
}
