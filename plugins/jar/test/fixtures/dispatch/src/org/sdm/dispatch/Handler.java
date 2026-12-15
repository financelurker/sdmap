// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.sdm.dispatch;

/** A generic interface: its implementations get a bridge method. */
public interface Handler<T> {
    void handle(T value);
}
