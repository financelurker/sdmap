// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.aop.report;

import org.aspectj.lang.annotation.After;
import org.aspectj.lang.annotation.Aspect;
import org.aspectj.lang.annotation.Before;
import org.aspectj.lang.annotation.Pointcut;

/** Pointcuts that ask for types, exceptions and nested classes. */
@Aspect
public class ReportAspect extends EntryAspect {
    @Override
    @Pointcut("execution(* io.sdmap.aop.report..export(..))")
    protected void entry() {
    }

    @After("within(io.sdmap.aop.report.*) && args(String)")
    public void text() {
    }

    @Before("execution(* (io.sdmap.aop.report.* && !*..*Config).*(..) throws java.io.IOException)")
    public void risky() {
    }

    @Before("bean(reportService.Part)")
    public void part() {
    }

    @Before("within(io.sdmap.aop.report.ReportService) && com.library.Pointcuts.known()")
    public void library() {
    }

    @Before("execution(* io.sdmap.aop.report.ReportService.titles(..)) || bean(other)")
    public void named() {
    }
}
