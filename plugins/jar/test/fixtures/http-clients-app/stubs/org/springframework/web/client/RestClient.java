// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.springframework.web.client;

import java.net.URI;
import java.util.function.Function;
import org.springframework.http.client.ClientHttpRequestInterceptor;
import org.springframework.web.util.UriBuilder;

/** Placeholder with the real name and the method names of the fluent API. */
public interface RestClient {
    static Builder builder() {
        return null;
    }

    static RestClient create(String baseUrl) {
        return null;
    }

    RequestHeadersUriSpec<?> get();

    interface Builder {
        Builder baseUrl(String baseUrl);

        Builder requestInterceptor(ClientHttpRequestInterceptor interceptor);

        RestClient build();
    }

    interface UriSpec<S extends RequestHeadersSpec<?>> {
        S uri(String uri, Object... vars);

        S uri(Function<UriBuilder, URI> uri);
    }

    interface RequestHeadersSpec<S extends RequestHeadersSpec<S>> {
        ResponseSpec retrieve();
    }

    interface RequestHeadersUriSpec<S extends RequestHeadersSpec<S>>
            extends UriSpec<S>, RequestHeadersSpec<S> {}

    interface ResponseSpec {
        <T> T body(Class<T> type);
    }
}
