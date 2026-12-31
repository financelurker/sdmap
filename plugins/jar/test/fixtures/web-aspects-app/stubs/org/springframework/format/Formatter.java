// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.springframework.format;

import java.util.Locale;

/** Placeholder with the real name. */
public interface Formatter<T> {
    T parse(String text, Locale locale);

    String print(T object, Locale locale);
}
