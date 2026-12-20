// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.clients.feign;

import feign.RequestInterceptor;
import feign.RequestTemplate;

/** Named in application.properties. */
public class PricingKeyInterceptor implements RequestInterceptor {
    @Override
    public void apply(RequestTemplate template) {}
}
