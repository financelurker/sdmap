// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.springframework.grpc.client;

import java.lang.annotation.ElementType;
import java.lang.annotation.Repeatable;
import java.lang.annotation.Retention;
import java.lang.annotation.RetentionPolicy;
import java.lang.annotation.Target;

/** Placeholder with the real name and members (Spring gRPC 1.1). */
@Target(ElementType.TYPE)
@Retention(RetentionPolicy.RUNTIME)
@Repeatable(ImportGrpcClients.Container.class)
public @interface ImportGrpcClients {
    String target() default "default";

    String prefix() default "";

    Class<?>[] types() default {};

    Class<?>[] value() default {};

    Class<?>[] basePackageClasses() default {};

    String[] basePackages() default {};

    /** The container of repeated annotations. */
    @Target(ElementType.TYPE)
    @Retention(RetentionPolicy.RUNTIME)
    @interface Container {
        ImportGrpcClients[] value();
    }
}
