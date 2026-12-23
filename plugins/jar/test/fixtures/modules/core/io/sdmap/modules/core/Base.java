// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.modules.core;

/** What the controllers of other modules inherit. */
public abstract class Base {
    protected String page(String text) {
        return "<p>" + text + "</p>";
    }

    public static String stamp(String text) {
        return text + " (core)";
    }
}
