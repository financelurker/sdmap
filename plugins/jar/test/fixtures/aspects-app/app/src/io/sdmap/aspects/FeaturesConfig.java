// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.aspects;

import org.springframework.cache.annotation.EnableCaching;
import org.springframework.context.annotation.Configuration;
import org.springframework.resilience.annotation.EnableResilientMethods;
import org.springframework.retry.annotation.EnableRetry;
import org.springframework.scheduling.annotation.EnableAsync;
import org.springframework.security.config.annotation.method.configuration.EnableMethodSecurity;

/** Switches on asynchronous methods, caching, retries and method security. */
@Configuration
@EnableAsync
@EnableCaching(order = 50)
@EnableRetry
@EnableResilientMethods
@EnableMethodSecurity(securedEnabled = true)
public class FeaturesConfig {
}
