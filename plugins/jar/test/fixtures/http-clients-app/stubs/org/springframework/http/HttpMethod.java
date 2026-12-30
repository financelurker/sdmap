// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.springframework.http;

/** Placeholder with the real name: HTTP methods as constants. */
public final class HttpMethod {
    public static final HttpMethod GET = new HttpMethod();
    public static final HttpMethod PUT = new HttpMethod();
    public static final HttpMethod POST = new HttpMethod();
    public static final HttpMethod DELETE = new HttpMethod();

    private HttpMethod() {}
}
