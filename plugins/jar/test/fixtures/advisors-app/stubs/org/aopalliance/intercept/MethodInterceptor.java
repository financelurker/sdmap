// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.aopalliance.intercept;

/** Placeholder with the real name. */
public interface MethodInterceptor extends org.aopalliance.aop.Advice {
    Object invoke(MethodInvocation invocation) throws Throwable;
}
