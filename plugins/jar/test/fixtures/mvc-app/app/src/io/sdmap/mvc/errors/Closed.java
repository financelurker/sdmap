// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.mvc.errors;

/** What some code makes of another error. */
public class Closed extends RuntimeException {
    public Closed(Throwable cause) {
        super(cause);
    }
}
