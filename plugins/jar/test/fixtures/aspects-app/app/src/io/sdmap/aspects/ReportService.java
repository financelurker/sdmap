// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.aspects;

import org.springframework.stereotype.Service;

/** Transactional through the method of its interface. */
@Service
public class ReportService implements ReportApi {
    @Override
    public String report() {
        return "";
    }

    public String plain() {
        return "";
    }
}
