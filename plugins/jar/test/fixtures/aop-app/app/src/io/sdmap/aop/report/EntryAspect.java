// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.aop.report;

import org.aspectj.lang.annotation.Aspect;
import org.aspectj.lang.annotation.Before;
import org.aspectj.lang.annotation.Pointcut;

/** Advice for a pointcut that each concrete aspect gives. */
@Aspect
public abstract class EntryAspect {
    @Pointcut
    protected abstract void entry();

    @Before("entry()")
    public void enter() {
    }
}
