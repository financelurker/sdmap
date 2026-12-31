// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.springframework.web.client;

/** Placeholder with the real name. */
public interface RestClient {
    static RestClient create() {
        return null;
    }

    Request get();

    /** Placeholder for the steps of a request. */
    interface Request {
        Request uri(String uri, Object... variables);

        Response retrieve();
    }

    /** Placeholder with the real method. */
    interface Response {
        <T> T body(Class<T> type);
    }
}
