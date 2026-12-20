// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.dispatch;

/** Overrides library methods that Words inherits. */
public class Letters extends Words {
    @Override
    public String get(int index) {
        return "a";
    }

    @Override
    public int size() {
        return 1;
    }
}
