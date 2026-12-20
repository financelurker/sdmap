// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.aspects;

import java.lang.annotation.ElementType;
import java.lang.annotation.Retention;
import java.lang.annotation.RetentionPolicy;
import java.lang.annotation.Target;
import org.springframework.transaction.annotation.Transactional;

/** A composed annotation: read-only transactions. */
@Retention(RetentionPolicy.RUNTIME)
@Target({ElementType.METHOD})
@Transactional(readOnly = true)
public @interface ReadOnlyTx {
}
