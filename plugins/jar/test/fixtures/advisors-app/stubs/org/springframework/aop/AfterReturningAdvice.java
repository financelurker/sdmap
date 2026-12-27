// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.springframework.aop;

/** Placeholder with the real name. */
public interface AfterReturningAdvice extends org.aopalliance.aop.Advice {
    void afterReturning(Object result, java.lang.reflect.Method method, Object[] args, Object target)
            throws Throwable;
}
