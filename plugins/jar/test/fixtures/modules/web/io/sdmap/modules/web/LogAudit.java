// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.modules.web;

import io.sdmap.modules.core.Audit;
import org.springframework.stereotype.Service;

/** Implements an interface of the core module. */
@Service
public class LogAudit implements Audit {
    @Override
    public void seen(String id) {
        System.out.println(id);
    }
}
