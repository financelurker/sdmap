// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.shop.label;

/** A method that the base class adds to those of Spring Data. */
public interface Checked<T> {
    T save(String reason, T entity);
}
