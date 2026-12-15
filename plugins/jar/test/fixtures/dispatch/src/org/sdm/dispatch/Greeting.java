// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.sdm.dispatch;

/** A greeting with a default method that calls an abstract one. */
public interface Greeting {
    String text();

    default String shout() {
        return text().toUpperCase();
    }
}
