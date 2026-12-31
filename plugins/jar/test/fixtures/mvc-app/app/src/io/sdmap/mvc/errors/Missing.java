// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.mvc.errors;

/** An error of the application. */
public class Missing extends RuntimeException {
    public Missing(String message) {
        super(message);
    }
}
