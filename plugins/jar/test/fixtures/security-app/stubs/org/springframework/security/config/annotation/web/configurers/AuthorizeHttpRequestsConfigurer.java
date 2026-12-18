// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.springframework.security.config.annotation.web.configurers;

import org.springframework.http.HttpMethod;
import org.springframework.security.web.util.matcher.RequestMatcher;

/** Placeholder with the real name and nested classes. */
public final class AuthorizeHttpRequestsConfigurer<H> {
    /** Placeholder with the real name. */
    public final class AuthorizationManagerRequestMatcherRegistry {
        public AuthorizedUrl requestMatchers(String... patterns) {
            return null;
        }

        public AuthorizedUrl requestMatchers(HttpMethod method, String... patterns) {
            return null;
        }

        public AuthorizedUrl requestMatchers(RequestMatcher... matchers) {
            return null;
        }

        public AuthorizedUrl anyRequest() {
            return null;
        }
    }

    /** Placeholder with the real name. */
    public class AuthorizedUrl {
        public AuthorizationManagerRequestMatcherRegistry permitAll() {
            return null;
        }

        public AuthorizationManagerRequestMatcherRegistry denyAll() {
            return null;
        }

        public AuthorizationManagerRequestMatcherRegistry authenticated() {
            return null;
        }

        public AuthorizationManagerRequestMatcherRegistry hasRole(String role) {
            return null;
        }

        public AuthorizationManagerRequestMatcherRegistry hasAnyRole(String... roles) {
            return null;
        }

        public AuthorizationManagerRequestMatcherRegistry hasAuthority(String authority) {
            return null;
        }

        public AuthorizationManagerRequestMatcherRegistry hasAnyAuthority(String... authorities) {
            return null;
        }
    }
}
