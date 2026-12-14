// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.springframework.data.jpa.repository.query;

import java.lang.annotation.Retention;
import java.lang.annotation.RetentionPolicy;

/** Placeholder with the real name. */
@Retention(RetentionPolicy.RUNTIME)
public @interface Procedure {
    String value() default "";

    String procedureName() default "";
}
