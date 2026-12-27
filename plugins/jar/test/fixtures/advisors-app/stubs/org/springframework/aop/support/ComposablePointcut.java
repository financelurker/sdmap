// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.springframework.aop.support;

import org.springframework.aop.Pointcut;

/** Placeholder with the real name. */
public class ComposablePointcut implements Pointcut {
    public ComposablePointcut(Pointcut pointcut) {
    }

    public ComposablePointcut union(Pointcut other) {
        return this;
    }

    public ComposablePointcut intersection(Pointcut other) {
        return this;
    }
}
