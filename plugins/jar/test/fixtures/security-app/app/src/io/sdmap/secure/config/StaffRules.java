// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.secure.config;

import org.springframework.security.config.annotation.web.builders.HttpSecurity;
import org.springframework.security.config.annotation.web.configurers.AuthorizeHttpRequestsConfigurer;

/** Rules with two implementations. */
public interface StaffRules {
    void add(AuthorizeHttpRequestsConfigurer<HttpSecurity>.AuthorizationManagerRequestMatcherRegistry auth);

    /** The rules of the day. */
    class Day implements StaffRules {
        @Override
        public void add(
                AuthorizeHttpRequestsConfigurer<HttpSecurity>.AuthorizationManagerRequestMatcherRegistry auth) {
            auth.requestMatchers("/staff/shift/**").permitAll();
        }
    }

    /** The rules of the night. */
    class Night implements StaffRules {
        @Override
        public void add(
                AuthorizeHttpRequestsConfigurer<HttpSecurity>.AuthorizationManagerRequestMatcherRegistry auth) {
            auth.requestMatchers("/staff/shift/**").denyAll();
        }
    }
}
