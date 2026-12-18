// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.springframework.security.config.annotation.web.configuration;

import org.springframework.security.config.annotation.web.builders.WebSecurity;

/** Placeholder with the real name. */
@FunctionalInterface
public interface WebSecurityCustomizer {
    void customize(WebSecurity web);
}
