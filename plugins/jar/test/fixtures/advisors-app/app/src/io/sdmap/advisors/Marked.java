// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.advisors;

import java.lang.annotation.Retention;
import java.lang.annotation.RetentionPolicy;

/** What the pointcuts for annotations look for. */
@Retention(RetentionPolicy.RUNTIME)
public @interface Marked {
}
