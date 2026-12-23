// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.modules.core;

/** Implemented by another module. */
public interface Audit {
    void seen(String id);
}
