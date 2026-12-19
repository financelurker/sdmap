// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.springframework.context.annotation;

public @interface Bean {
    String[] name() default {};
    String[] value() default {};
}
