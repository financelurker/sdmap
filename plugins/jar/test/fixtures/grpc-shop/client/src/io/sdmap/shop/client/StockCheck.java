// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.shop.client;

import io.sdmap.shop.api.Basket;
import io.sdmap.shop.api.WarehouseGrpc;

/** A plain client on a channel of GrpcChannels whose target comes from the environment. */
public class StockCheck {
    public String check(String customer, String item) {
        Basket basket = Basket.newBuilder().setCustomer(customer).addItems(item).build();
        return WarehouseGrpc.newBlockingStub(GrpcChannels.audit()).reserve(basket).getId();
    }
}
