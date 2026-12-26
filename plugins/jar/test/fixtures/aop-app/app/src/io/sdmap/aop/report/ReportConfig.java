// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.aop.report;

import org.springframework.context.annotation.Configuration;
import org.springframework.context.annotation.Import;

/** Makes the aspect a bean: it has no stereotype of its own. */
@Configuration
@Import(ReportAspect.class)
public class ReportConfig {
}
