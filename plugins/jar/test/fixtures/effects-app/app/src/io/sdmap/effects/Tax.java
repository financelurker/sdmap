// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.effects;

/** Two beans implement it: a call on one of them may reach either. */
public interface Tax {
    void add(String item);
}
