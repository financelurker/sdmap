// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.cb;

/** Stores orders. */
public interface Keeping {
    void keep(Order order);

    void keepAlone(Order order);
}
