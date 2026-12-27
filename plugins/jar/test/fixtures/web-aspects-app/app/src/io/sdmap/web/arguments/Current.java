// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.web.arguments;

import java.lang.annotation.Retention;
import java.lang.annotation.RetentionPolicy;

/** Asks for something of the current request. */
@Retention(RetentionPolicy.RUNTIME)
public @interface Current {
}
