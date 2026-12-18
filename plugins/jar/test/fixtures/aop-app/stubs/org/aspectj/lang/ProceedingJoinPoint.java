// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.aspectj.lang;

/** Placeholder with the real name. */
public interface ProceedingJoinPoint extends JoinPoint {
    Object proceed() throws Throwable;
}
