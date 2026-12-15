// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.springframework.grpc.server.service;

import io.grpc.ServerInterceptor;
import java.lang.annotation.ElementType;
import java.lang.annotation.Retention;
import java.lang.annotation.RetentionPolicy;
import java.lang.annotation.Target;
import org.springframework.stereotype.Service;

/** Placeholder with the real name, members and meta-annotation (Spring gRPC 1.1). */
@Target({ElementType.TYPE, ElementType.METHOD})
@Retention(RetentionPolicy.RUNTIME)
@Service
public @interface GrpcService {
    Class<? extends ServerInterceptor>[] interceptors() default {};

    String[] interceptorNames() default {};

    boolean blendWithGlobalInterceptors() default false;
}
