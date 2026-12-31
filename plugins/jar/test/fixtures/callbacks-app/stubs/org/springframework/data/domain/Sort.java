// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.springframework.data.domain;

/** Placeholder with the real name and method names. */
public class Sort {
    public static Sort by(String... properties) {
        return new Sort();
    }

    public Sort descending() {
        return this;
    }
}
