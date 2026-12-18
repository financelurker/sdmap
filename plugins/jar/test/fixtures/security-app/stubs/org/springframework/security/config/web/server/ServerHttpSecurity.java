// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.springframework.security.config.web.server;

import org.springframework.http.HttpMethod;
import org.springframework.security.config.Customizer;
import org.springframework.security.web.server.SecurityWebFilterChain;

/** Placeholder with the real name and nested classes. */
public class ServerHttpSecurity {
    public ServerHttpSecurity authorizeExchange(Customizer<AuthorizeExchangeSpec> c) {
        return this;
    }

    public SecurityWebFilterChain build() {
        return null;
    }

    /** Placeholder with the real name. */
    public class AuthorizeExchangeSpec {
        public Access pathMatchers(String... patterns) {
            return null;
        }

        public Access pathMatchers(HttpMethod method, String... patterns) {
            return null;
        }

        public Access anyExchange() {
            return null;
        }

        /** Placeholder with the real name. */
        public final class Access {
            public AuthorizeExchangeSpec permitAll() {
                return null;
            }

            public AuthorizeExchangeSpec denyAll() {
                return null;
            }

            public AuthorizeExchangeSpec authenticated() {
                return null;
            }

            public AuthorizeExchangeSpec hasRole(String role) {
                return null;
            }
        }
    }
}
