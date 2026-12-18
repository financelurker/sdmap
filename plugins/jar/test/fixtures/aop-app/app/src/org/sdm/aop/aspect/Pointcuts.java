// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.sdm.aop.aspect;

import org.aspectj.lang.annotation.Pointcut;
import org.sdm.aop.audit.Audited;

/** Named pointcuts, shared by the aspects. */
public class Pointcuts {
    @Pointcut("within(org.sdm.aop.service..*)")
    public void service() {
    }

    @Pointcut("@annotation(audited)")
    public void audited(Audited audited) {
    }
}
