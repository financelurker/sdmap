// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.advisors;

import java.lang.reflect.Method;
import org.aopalliance.intercept.MethodInterceptor;
import org.aopalliance.intercept.MethodInvocation;
import org.springframework.aop.AfterReturningAdvice;
import org.springframework.aop.MethodBeforeAdvice;
import org.springframework.aop.ThrowsAdvice;
import org.springframework.stereotype.Component;

/** Each kind of advice of Spring's AOP API. */
public class Advices {
    public static class Before implements MethodBeforeAdvice {
        @Override
        public void before(Method method, Object[] args, Object target) {
            System.out.println("before");
        }
    }

    public static class Returned implements AfterReturningAdvice {
        @Override
        public void afterReturning(Object result, Method method, Object[] args, Object target) {
            System.out.println("returned");
        }
    }

    public static class Failed implements ThrowsAdvice {
        public void afterThrowing(IllegalArgumentException e) {
            System.out.println("failed");
        }
    }

    /** Never goes on to the method. */
    public static class Off implements MethodInterceptor {
        @Override
        public Object invoke(MethodInvocation invocation) {
            return null;
        }
    }

    /** A bean, which an advisor gets injected. */
    @Component
    public static class Injected implements MethodInterceptor {
        @Override
        public Object invoke(MethodInvocation invocation) throws Throwable {
            return invocation.proceed();
        }
    }

    /** The advice of the advisor in XML. */
    public static class InXml implements MethodInterceptor {
        @Override
        public Object invoke(MethodInvocation invocation) throws Throwable {
            return invocation.proceed();
        }
    }
}
