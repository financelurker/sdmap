// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.springframework.format;

/** Placeholder with the real name. */
public interface FormatterRegistry {
    void addFormatter(Formatter<?> formatter);
}
