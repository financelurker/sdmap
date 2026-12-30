// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.springframework.http;

/** Placeholder with the real name. */
public class ResponseEntity<T> {
    public ResponseEntity(T body, HttpStatus status) {}

    public static BodyBuilder status(HttpStatus status) {
        return null;
    }

    public static <T> ResponseEntity<T> ok(T body) {
        return null;
    }

    public static BodyBuilder badRequest() {
        return null;
    }

    public interface BodyBuilder {
        <T> ResponseEntity<T> body(T body);
    }
}
