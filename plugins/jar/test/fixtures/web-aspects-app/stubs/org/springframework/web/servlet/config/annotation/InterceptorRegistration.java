// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.springframework.web.servlet.config.annotation;

/** Placeholder with the real name. */
public class InterceptorRegistration {
    public InterceptorRegistration addPathPatterns(String... patterns) {
        return this;
    }

    public InterceptorRegistration excludePathPatterns(String... patterns) {
        return this;
    }

    public InterceptorRegistration order(int order) {
        return this;
    }
}
