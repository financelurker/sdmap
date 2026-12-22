// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.effects;

/** One bean implements it: a call reaches that bean for sure. */
public interface Carrier {
    void book(String item);
}
