// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.mvc.injected;

/** Keeps a name that a {@code @Bean} method gets from the configuration. */
public class Tables {
    final String name;

    Tables(String name) {
        this.name = name;
    }
}
