// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.advisors;

import java.lang.reflect.Method;
import org.aopalliance.intercept.MethodInterceptor;
import org.springframework.aop.support.StaticMethodMatcherPointcutAdvisor;
import org.springframework.stereotype.Component;

/** An advisor whose own code decides which methods it advises. */
@Component
public class OwnAdvisor extends StaticMethodMatcherPointcutAdvisor {
    public OwnAdvisor() {
        setAdvice((MethodInterceptor) invocation -> invocation.proceed());
    }

    @Override
    public boolean matches(Method method, Class<?> type) {
        return method.getParameterCount() == 0;
    }
}
