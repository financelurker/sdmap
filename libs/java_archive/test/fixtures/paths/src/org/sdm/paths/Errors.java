// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.sdm.paths;

/** Validation errors, like Spring's. */
public interface Errors {
    boolean hasErrors();

    void rejectValue(String field, String code);
}
