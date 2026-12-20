// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.aop.aspect;

import org.aspectj.lang.annotation.After;
import org.aspectj.lang.annotation.AfterReturning;
import org.aspectj.lang.annotation.AfterThrowing;
import org.aspectj.lang.annotation.Aspect;
import org.aspectj.lang.annotation.Before;
import io.sdmap.aop.audit.Audited;
import org.springframework.core.annotation.Order;
import org.springframework.stereotype.Component;

/** Audits, checks and failure reports, with named pointcuts and bound parameters. */
@Aspect
@Component
@Order(2)
public class AuditAspect {
    @AfterReturning(
            pointcut = "io.sdmap.aop.aspect.Pointcuts.service() && io.sdmap.aop.aspect.Pointcuts.audited(audited)",
            returning = "result")
    public void audit(Audited audited, Object result) {
    }

    @Before("bean(*Repository) && !execution(* find*(..))")
    public void check() {
    }

    @AfterThrowing(pointcut = "within(io.sdmap.aop.web..*) && args(id, ..)", throwing = "failure")
    public void failed(String id, Exception failure) {
    }

    @After("cflow(execution(* io.sdmap.aop.web..*(..)))")
    public void deep() {
    }

    @Before("execution(* io.sdmap.aop.service.MoneyUtil.*(..))")
    public void money() {
    }
}
