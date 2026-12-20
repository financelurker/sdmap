// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.clients.feign;

import org.springframework.cloud.openfeign.FeignClient;
import org.springframework.web.bind.annotation.GetMapping;

/** The inventory service, with a configuration of its own. */
@FeignClient(name = "inventory", configuration = InventoryFeignConfig.class)
public interface InventoryApi {
    @GetMapping("/stock")
    String stock();
}
