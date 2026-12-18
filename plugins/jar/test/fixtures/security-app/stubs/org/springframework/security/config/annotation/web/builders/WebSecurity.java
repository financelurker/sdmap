// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.springframework.security.config.annotation.web.builders;

/** Placeholder with the real name and nested class. */
public final class WebSecurity {
    public IgnoredRequestConfigurer ignoring() {
        return new IgnoredRequestConfigurer();
    }

    /** Placeholder with the real name. */
    public class IgnoredRequestConfigurer {
        public IgnoredRequestConfigurer requestMatchers(String... patterns) {
            return this;
        }
    }
}
