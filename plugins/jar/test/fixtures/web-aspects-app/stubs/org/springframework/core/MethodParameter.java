// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.springframework.core;

import java.lang.annotation.Annotation;

/** Placeholder with the real name. */
public class MethodParameter {
    public Class<?> getParameterType() {
        return null;
    }

    public <A extends Annotation> boolean hasParameterAnnotation(Class<A> type) {
        return false;
    }

    public <A extends Annotation> A getParameterAnnotation(Class<A> type) {
        return null;
    }
}
