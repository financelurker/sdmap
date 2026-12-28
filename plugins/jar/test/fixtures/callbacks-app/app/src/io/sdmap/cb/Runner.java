// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.cb;

/** Runs a statement, or not: a lambda may stand for it. */
public interface Runner {
    void run(String sql);
}
