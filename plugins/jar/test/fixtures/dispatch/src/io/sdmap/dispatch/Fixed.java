// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.dispatch;

/** A final class: calls of its methods are never dispatched. */
public final class Fixed {
    public String value() {
        return "fixed";
    }
}
