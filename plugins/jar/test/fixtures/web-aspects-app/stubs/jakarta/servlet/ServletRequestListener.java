// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package jakarta.servlet;

/** Placeholder with the real name. */
public interface ServletRequestListener {
    default void requestInitialized(ServletRequestEvent event) {}

    default void requestDestroyed(ServletRequestEvent event) {}
}
