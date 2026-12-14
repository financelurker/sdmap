// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.springframework.web.client;

import org.springframework.http.HttpMethod;

/** Placeholder with the real name and the method names of the fluent API. */
public interface RestClient {
    static RestClient create(String baseUrl) {
        return null;
    }

    static Builder builder() {
        return null;
    }

    RequestHeadersUriSpec<?> get();

    RequestBodyUriSpec post();

    RequestBodyUriSpec method(HttpMethod method);

    interface Builder {
        Builder baseUrl(String baseUrl);

        RestClient build();
    }

    interface UriSpec<S extends RequestHeadersSpec<?>> {
        S uri(String uri, Object... vars);
    }

    interface RequestHeadersSpec<S extends RequestHeadersSpec<S>> {
        ResponseSpec retrieve();
    }

    interface RequestHeadersUriSpec<S extends RequestHeadersSpec<S>>
            extends UriSpec<S>, RequestHeadersSpec<S> {}

    interface RequestBodySpec extends RequestHeadersSpec<RequestBodySpec> {
        RequestBodySpec body(Object body);
    }

    interface RequestBodyUriSpec extends RequestBodySpec, RequestHeadersUriSpec<RequestBodySpec> {}

    interface ResponseSpec {
        <T> T body(Class<T> type);
    }
}
