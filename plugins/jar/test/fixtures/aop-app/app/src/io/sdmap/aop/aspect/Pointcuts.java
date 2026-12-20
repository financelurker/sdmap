// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.aop.aspect;

import org.aspectj.lang.annotation.Pointcut;
import io.sdmap.aop.audit.Audited;

/** Named pointcuts, shared by the aspects. */
public class Pointcuts {
    @Pointcut("within(io.sdmap.aop.service..*)")
    public void service() {
    }

    @Pointcut("@annotation(audited)")
    public void audited(Audited audited) {
    }
}
