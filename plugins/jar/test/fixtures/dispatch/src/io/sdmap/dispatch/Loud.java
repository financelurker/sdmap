// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.dispatch;

/** Overrides a method and calls the overridden one through super. */
public class Loud extends Polite {
    @Override
    public String text() {
        return super.text() + "!";
    }
}
