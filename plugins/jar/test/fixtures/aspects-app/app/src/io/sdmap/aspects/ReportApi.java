// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.aspects;

import org.springframework.transaction.annotation.Transactional;

/** A transactional method declared on an interface. */
public interface ReportApi {
    @Transactional(timeout = 30)
    String report();
}
