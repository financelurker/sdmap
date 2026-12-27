// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.springframework.core.convert.converter;

/** Placeholder with the real name. */
public interface Converter<S, T> {
    T convert(S source);
}
