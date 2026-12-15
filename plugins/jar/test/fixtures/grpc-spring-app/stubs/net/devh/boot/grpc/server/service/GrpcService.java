// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package net.devh.boot.grpc.server.service;

import java.lang.annotation.ElementType;
import java.lang.annotation.Retention;
import java.lang.annotation.RetentionPolicy;
import java.lang.annotation.Target;
import org.springframework.context.annotation.Bean;
import org.springframework.stereotype.Service;

/** Placeholder with the real name, targets and meta-annotations (grpc-spring 3.1). */
@Target({ElementType.TYPE, ElementType.METHOD})
@Retention(RetentionPolicy.RUNTIME)
@Service
@Bean
public @interface GrpcService {
    Class<?>[] interceptors() default {};

    String[] interceptorNames() default {};

    boolean sortInterceptors() default false;
}
