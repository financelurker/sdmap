// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.springframework.web.client;

import org.springframework.http.HttpMethod;

/** Placeholder with the real name and method names. */
public class RestTemplate {
    public <T> T getForObject(String url, Class<T> type, Object... vars) {
        return null;
    }

    public <T> T postForObject(String url, Object body, Class<T> type, Object... vars) {
        return null;
    }

    public <T> T exchange(String url, HttpMethod method, Object entity, Class<T> type, Object... vars) {
        return null;
    }
}
