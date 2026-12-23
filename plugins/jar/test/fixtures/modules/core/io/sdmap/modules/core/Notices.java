// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.modules.core;

/** The service other modules get injected. */
public interface Notices {
    Notice find(String id);
}
