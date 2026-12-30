// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.springframework.http;

import java.net.URI;

/** Placeholder with the real name and method names. */
public class RequestEntity<T> {
    public RequestEntity(T body, HttpMethod method, URI url) {}

    public static HeadersBuilder<?> get(URI url) {
        return null;
    }

    public static BodyBuilder post(URI url) {
        return null;
    }

    public interface HeadersBuilder<B extends HeadersBuilder<B>> {
        B header(String name, String... values);

        RequestEntity<Void> build();
    }

    public interface BodyBuilder extends HeadersBuilder<BodyBuilder> {
        <T> RequestEntity<T> body(T body);
    }
}
