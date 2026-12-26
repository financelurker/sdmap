// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.aop.report;

import java.io.IOException;
import java.util.List;
import org.springframework.stereotype.Component;
import org.springframework.stereotype.Service;

/** Reports: an argument of any type, a declared exception and a nested bean. */
@Service
public class ReportService {
    public void export(Object target) throws IOException {
    }

    public List<String> titles() {
        return List.of();
    }

    /** A bean named reportService.Part. */
    @Component
    public static class Part {
        public void export(String name) {
        }
    }
}
