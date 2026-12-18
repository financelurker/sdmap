// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.springframework.security.config.annotation.web.builders;

import org.springframework.security.config.Customizer;
import org.springframework.security.config.annotation.web.configurers.AuthorizeHttpRequestsConfigurer;
import org.springframework.security.web.DefaultSecurityFilterChain;
import org.springframework.security.web.util.matcher.RequestMatcher;

/** Placeholder with the real name and methods. */
public final class HttpSecurity {
    public HttpSecurity securityMatcher(String... patterns) {
        return this;
    }

    public HttpSecurity securityMatcher(RequestMatcher matcher) {
        return this;
    }

    public HttpSecurity authorizeHttpRequests(
            Customizer<AuthorizeHttpRequestsConfigurer<HttpSecurity>.AuthorizationManagerRequestMatcherRegistry> c) {
        return this;
    }

    public DefaultSecurityFilterChain build() {
        return null;
    }
}
