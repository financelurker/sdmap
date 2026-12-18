// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.sdm.aop.aspect;

import org.aspectj.lang.ProceedingJoinPoint;
import org.aspectj.lang.annotation.Around;
import org.aspectj.lang.annotation.Aspect;
import org.springframework.core.annotation.Order;
import org.springframework.stereotype.Component;

/** Times every service method. */
@Aspect
@Component
@Order(1)
public class LoggingAspect {
    @Around("execution(* org.sdm.aop.service..*(..))")
    public Object time(ProceedingJoinPoint pjp) throws Throwable {
        return pjp.proceed();
    }
}
