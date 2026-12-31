// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.web.callbacks;

import jakarta.servlet.Filter;
import org.springframework.boot.web.servlet.FilterRegistrationBean;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.format.FormatterRegistry;
import org.springframework.web.servlet.config.annotation.WebMvcConfigurer;

/** Filters written as lambdas, and a formatter. */
@Configuration
public class CallbackConfig implements WebMvcConfigurer {
    @Bean
    public Filter stamping() {
        return (request, response, chain) -> chain.doFilter(request, response);
    }

    @Bean
    public FilterRegistrationBean<Filter> counting() {
        FilterRegistrationBean<Filter> registration =
                new FilterRegistrationBean<>((request, response, chain) -> chain.doFilter(request, response));
        registration.addUrlPatterns("/api/stock/*");
        return registration;
    }

    @Override
    public void addFormatters(FormatterRegistry registry) {
        registry.addFormatter(new LevelFormatter());
    }
}
