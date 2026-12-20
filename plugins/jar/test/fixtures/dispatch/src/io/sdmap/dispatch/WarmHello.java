// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.dispatch;

/** Overrides the default method of its super interface: more specific. */
public interface WarmHello extends Hello {
    @Override
    default String hello() {
        return "warm hello";
    }
}
