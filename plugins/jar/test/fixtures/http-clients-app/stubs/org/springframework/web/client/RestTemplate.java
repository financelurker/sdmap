// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.springframework.web.client;

import java.util.List;
import org.springframework.http.RequestEntity;
import org.springframework.http.client.ClientHttpRequestInterceptor;

/** Placeholder with the real name and method names. */
public class RestTemplate {
    public <T> T getForObject(String url, Class<T> type, Object... vars) {
        return null;
    }

    public <T> T postForObject(String url, Object body, Class<T> type, Object... vars) {
        return null;
    }

    public <T> T exchange(RequestEntity<?> request, Class<T> type) {
        return null;
    }

    public void setInterceptors(List<ClientHttpRequestInterceptor> interceptors) {}

    public List<ClientHttpRequestInterceptor> getInterceptors() {
        return null;
    }
}
