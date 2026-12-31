// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.springframework.web.server;

/** Placeholder with the real name. */
public class ResponseStatusException extends RuntimeException {
    public ResponseStatusException(org.springframework.http.HttpStatus status) {
    }
}
