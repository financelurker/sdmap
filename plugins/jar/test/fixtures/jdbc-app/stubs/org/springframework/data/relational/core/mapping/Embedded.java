// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.springframework.data.relational.core.mapping;

import java.lang.annotation.Retention;
import java.lang.annotation.RetentionPolicy;

public @interface Embedded {
    @Retention(RetentionPolicy.RUNTIME)
    @interface Nullable {
        String prefix() default "";
    }
}
