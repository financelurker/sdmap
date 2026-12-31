// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package jakarta.persistence;

import java.lang.annotation.Retention;
import java.lang.annotation.RetentionPolicy;

/** Placeholder with the real name and attributes. */
@Retention(RetentionPolicy.RUNTIME)
public @interface Converter {
    boolean autoApply() default false;
}
