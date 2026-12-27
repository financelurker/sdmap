// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.springframework.aop.support;

import org.springframework.aop.ClassFilter;

/** Placeholder with the real name. */
public abstract class StaticMethodMatcherPointcut implements org.springframework.aop.Pointcut {
    public void setClassFilter(ClassFilter filter) {
    }

    public abstract boolean matches(java.lang.reflect.Method method, Class<?> type);
}
