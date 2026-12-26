// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.aop.archive;

import java.util.HashMap;
import java.util.Map;
import org.aspectj.lang.ProceedingJoinPoint;
import org.aspectj.lang.annotation.AfterReturning;
import org.aspectj.lang.annotation.Around;
import org.aspectj.lang.annotation.Aspect;
import org.aspectj.lang.annotation.Before;
import org.springframework.stereotype.Component;

/** Advice that goes on to the method always, under a condition or never. */
@Aspect
@Component
public class ArchiveAspect {
    interface Step {
        Object run() throws Throwable;
    }

    private final Map<String, Object> cache = new HashMap<>();

    @Around("execution(* io.sdmap.aop.archive.ArchiveService.store(..))")
    public Object timed(ProceedingJoinPoint call) throws Throwable {
        return in(() -> call.proceed());
    }

    private static Object in(Step step) throws Throwable {
        return step.run();
    }

    @Around("execution(* io.sdmap.aop.archive.ArchiveService.find(..))")
    public Object cached(ProceedingJoinPoint call) throws Throwable {
        Object known = cache.get("last");
        if (known != null) {
            return known;
        }
        return call.proceed();
    }

    @Around("execution(* io.sdmap.aop.archive.ArchiveService.drop(..))")
    public Object skipped(ProceedingJoinPoint call) {
        return null;
    }

    @Before("execution(* io.sdmap.aop.archive.ArchiveService.close(..))")
    public void refused() {
        throw new UnsupportedOperationException();
    }

    @AfterReturning(pointcut = "execution(* io.sdmap.aop.archive.ArchiveService.*(..))", returning = "text")
    public void returned(String text) {
    }
}
