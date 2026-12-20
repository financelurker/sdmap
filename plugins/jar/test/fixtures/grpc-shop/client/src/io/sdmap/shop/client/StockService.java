// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.shop.client;

import io.grpc.ManagedChannel;
import io.sdmap.shop.api.Basket;
import io.sdmap.shop.api.WarehouseGrpc;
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
