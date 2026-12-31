// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.springframework.data.jpa.repository;

import java.lang.annotation.Retention;
import java.lang.annotation.RetentionPolicy;

/** Placeholder with the real name and method names. */
@Retention(RetentionPolicy.RUNTIME)
public @interface EntityGraph {
    String[] attributePaths() default {};
}
