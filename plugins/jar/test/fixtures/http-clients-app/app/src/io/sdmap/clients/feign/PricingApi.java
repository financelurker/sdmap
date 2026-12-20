// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.clients.feign;

import org.springframework.cloud.openfeign.FeignClient;
import org.springframework.web.bind.annotation.GetMapping;

/** The pricing service, with only the interceptors of every Feign client. */
@FeignClient(name = "pricing")
public interface PricingApi {
    @GetMapping("/prices")
    String prices();
}
