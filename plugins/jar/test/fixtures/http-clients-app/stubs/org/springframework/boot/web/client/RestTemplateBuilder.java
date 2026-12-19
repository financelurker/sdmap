// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.springframework.boot.web.client;

import org.springframework.http.client.ClientHttpRequestInterceptor;
import org.springframework.web.client.RestTemplate;

/** Placeholder with the real name and method names. */
public class RestTemplateBuilder {
    public RestTemplateBuilder rootUri(String uri) {
        return this;
    }

    public RestTemplateBuilder additionalInterceptors(ClientHttpRequestInterceptor... interceptors) {
        return this;
    }

    public RestTemplate build() {
        return new RestTemplate();
    }
}
