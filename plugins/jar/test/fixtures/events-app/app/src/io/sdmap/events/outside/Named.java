// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.events.outside;

import java.lang.annotation.Retention;
import java.lang.annotation.RetentionPolicy;

/** An annotation of the application that names where an event goes. */
@Retention(RetentionPolicy.RUNTIME)
public @interface Named {
    String value();
}
