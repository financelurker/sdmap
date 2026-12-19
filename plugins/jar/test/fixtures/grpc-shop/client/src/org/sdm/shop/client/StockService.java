// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.sdm.shop.client;

import io.grpc.ManagedChannel;
import org.sdm.shop.api.Basket;
import org.sdm.shop.api.WarehouseGrpc;
import org.springframework.stereotype.Service;

/** Its channel's target comes from an environment variable. */
@Service
public class StockService {
    private final WarehouseGrpc.WarehouseBlockingStub warehouse;

    public StockService(ManagedChannel stockChannel) {
        this.warehouse = WarehouseGrpc.newBlockingStub(stockChannel);
    }

    public String hold(String customer, String item) {
        Basket basket = Basket.newBuilder().setCustomer(customer).addItems(item).build();
        return warehouse.reserve(basket).getId();
    }
}
