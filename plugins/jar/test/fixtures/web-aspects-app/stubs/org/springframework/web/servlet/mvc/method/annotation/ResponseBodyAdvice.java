// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.springframework.web.servlet.mvc.method.annotation;

/** Placeholder with the real name. */
public interface ResponseBodyAdvice<T> {
    boolean supports(org.springframework.core.MethodParameter returnType, Class<?> converterType);

    T beforeBodyWrite(T body, org.springframework.core.MethodParameter returnType, Object request, Object response);
}
