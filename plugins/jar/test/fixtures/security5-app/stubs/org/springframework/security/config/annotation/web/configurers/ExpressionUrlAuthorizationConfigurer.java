// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.springframework.security.config.annotation.web.configurers;

import org.springframework.http.HttpMethod;

/** Placeholder with the real name and nested classes. */
public final class ExpressionUrlAuthorizationConfigurer<H> {
    /** Placeholder with the real name. */
    public final class ExpressionInterceptUrlRegistry {
        public AuthorizedUrl antMatchers(String... patterns) {
            return null;
        }

        public AuthorizedUrl antMatchers(HttpMethod method, String... patterns) {
            return null;
        }

        public MvcMatchersAuthorizedUrl mvcMatchers(String... patterns) {
            return null;
        }

        public AuthorizedUrl anyRequest() {
            return null;
        }
    }

    /** Placeholder with the real name. */
    public class AuthorizedUrl {
        public ExpressionInterceptUrlRegistry permitAll() {
            return null;
        }

        public ExpressionInterceptUrlRegistry authenticated() {
            return null;
        }

        public ExpressionInterceptUrlRegistry hasRole(String role) {
            return null;
        }

        public ExpressionInterceptUrlRegistry access(String attribute) {
            return null;
        }
    }

    /** Placeholder with the real name. */
    public final class MvcMatchersAuthorizedUrl extends AuthorizedUrl {
    }
}
