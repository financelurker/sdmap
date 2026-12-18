// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.springframework.web.servlet.config.annotation;

/** Placeholder with the real name. */
public interface WebMvcConfigurer {
    default void addInterceptors(InterceptorRegistry registry) {
    }
}
