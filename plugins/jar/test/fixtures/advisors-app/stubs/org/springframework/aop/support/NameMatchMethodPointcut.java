// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.springframework.aop.support;

/** Placeholder with the real name. */
public class NameMatchMethodPointcut extends StaticMethodMatcherPointcut {
    public NameMatchMethodPointcut addMethodName(String name) {
        return this;
    }

    @Override
    public boolean matches(java.lang.reflect.Method method, Class<?> type) {
        return false;
    }
}
