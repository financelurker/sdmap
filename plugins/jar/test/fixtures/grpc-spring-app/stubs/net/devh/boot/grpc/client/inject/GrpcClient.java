// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package net.devh.boot.grpc.client.inject;

import java.lang.annotation.ElementType;
import java.lang.annotation.Retention;
import java.lang.annotation.RetentionPolicy;
import java.lang.annotation.Target;

/** Placeholder with the real name and members (grpc-spring 3.1). */
@Target({ElementType.ANNOTATION_TYPE, ElementType.FIELD, ElementType.METHOD, ElementType.PARAMETER})
@Retention(RetentionPolicy.RUNTIME)
public @interface GrpcClient {
    String value();

    Class<?>[] interceptors() default {};

    String[] interceptorNames() default {};

    boolean sortInterceptors() default false;
}
