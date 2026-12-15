// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.grpc.stub.annotations;

import io.grpc.MethodDescriptor.MethodType;
import java.lang.annotation.Retention;
import java.lang.annotation.RetentionPolicy;

/** Placeholder with the real name, members and retention. */
@Retention(RetentionPolicy.CLASS)
public @interface RpcMethod {
    String fullMethodName();

    Class<?> requestType();

    Class<?> responseType();

    MethodType methodType();
}
