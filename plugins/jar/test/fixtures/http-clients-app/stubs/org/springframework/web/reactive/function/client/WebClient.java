// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.springframework.web.reactive.function.client;

/** Placeholder with the real name and the method names of the fluent API. */
public interface WebClient {
    static Builder builder() {
        return null;
    }

    RequestHeadersUriSpec<?> get();

    interface Builder {
        Builder baseUrl(String baseUrl);

        Builder filter(ExchangeFilterFunction filter);

        WebClient build();
    }

    interface UriSpec<S extends RequestHeadersSpec<?>> {
        S uri(String uri, Object... vars);
    }

    interface RequestHeadersSpec<S extends RequestHeadersSpec<S>> {
        Object retrieve();
    }

    interface RequestHeadersUriSpec<S extends RequestHeadersSpec<S>>
            extends UriSpec<S>, RequestHeadersSpec<S> {}
}
