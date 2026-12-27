// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.advisors;

import java.lang.reflect.Method;
import org.springframework.aop.support.StaticMethodMatcherPointcut;

/** A pointcut whose own code decides. */
public class OwnPointcut extends StaticMethodMatcherPointcut {
    @Override
    public boolean matches(Method method, Class<?> type) {
        return type == Orders.class;
    }
}
