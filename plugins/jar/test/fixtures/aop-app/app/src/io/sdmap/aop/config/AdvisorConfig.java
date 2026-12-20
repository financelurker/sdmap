// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.aop.config;

import org.springframework.aop.support.DefaultPointcutAdvisor;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;

/** A programmatic advisor, which is not read yet. */
@Configuration
public class AdvisorConfig {
    @Bean
    public DefaultPointcutAdvisor advisor() {
        return new DefaultPointcutAdvisor();
    }
}
