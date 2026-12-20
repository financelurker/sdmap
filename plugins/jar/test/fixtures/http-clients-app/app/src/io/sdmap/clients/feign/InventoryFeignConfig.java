// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.clients.feign;

import feign.RequestInterceptor;
import org.springframework.context.annotation.Bean;

/** The configuration of the inventory client only: not a @Configuration. */
public class InventoryFeignConfig {
    @Bean
    public RequestInterceptor inventoryKey() {
        return template -> template.header("X-Key", "inventory");
    }
}
