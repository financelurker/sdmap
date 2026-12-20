// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.clients.feign;

import org.springframework.stereotype.Service;

/** Calls both Feign clients. */
@Service
public class StockReport {
    private final InventoryApi inventory;
    private final PricingApi pricing;

    public StockReport(InventoryApi inventory, PricingApi pricing) {
        this.inventory = inventory;
        this.pricing = pricing;
    }

    public String report() {
        return inventory.stock() + pricing.prices();
    }
}
