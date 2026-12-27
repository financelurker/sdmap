// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.springframework.aop.support.annotation;

import java.lang.annotation.Annotation;

/** Placeholder with the real name. */
public class AnnotationMatchingPointcut implements org.springframework.aop.Pointcut {
    public AnnotationMatchingPointcut(Class<? extends Annotation> type) {
    }

    public static AnnotationMatchingPointcut forMethodAnnotation(
            Class<? extends Annotation> type) {
        return null;
    }
}
