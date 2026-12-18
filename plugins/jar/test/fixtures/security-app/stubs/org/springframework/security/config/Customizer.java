// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.springframework.security.config;

/** Placeholder with the real name. */
@FunctionalInterface
public interface Customizer<T> {
    void customize(T t);
}
