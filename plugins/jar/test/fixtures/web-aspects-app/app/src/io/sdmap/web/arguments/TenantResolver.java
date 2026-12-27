// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.web.arguments;

import org.springframework.core.MethodParameter;
import org.springframework.stereotype.Component;
import org.springframework.web.method.support.HandlerMethodArgumentResolver;

/** Asks for an annotation and a type. */
@Component
public class TenantResolver implements HandlerMethodArgumentResolver {
    @Override
    public boolean supportsParameter(MethodParameter parameter) {
        return parameter.hasParameterAnnotation(Current.class)
                && parameter.getParameterType().equals(Tenant.class);
    }

    @Override
    public Object resolveArgument(MethodParameter parameter) {
        return null;
    }
}
