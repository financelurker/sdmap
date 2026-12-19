// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.sdm.shop.client;

import org.sdm.shop.api.Basket;
import org.sdm.shop.api.WarehouseGrpc;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.stereotype.Service;

@Service
public class ReturnService {
    @Autowired
    private WarehouseGrpc.WarehouseBlockingStub warehouse;

    public String restock(String customer, String item) {
        Basket basket = Basket.newBuilder().setCustomer(customer).addItems(item).build();
        return warehouse.reserve(basket).getId();
    }
}
