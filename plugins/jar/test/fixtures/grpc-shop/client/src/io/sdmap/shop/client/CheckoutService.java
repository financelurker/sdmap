// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.shop.client;

import net.devh.boot.grpc.client.inject.GrpcClient;
import io.sdmap.shop.api.Basket;
import io.sdmap.shop.api.PricingGrpc;
import io.sdmap.shop.api.WarehouseGrpc;
import org.springframework.stereotype.Service;

@Service
public class CheckoutService {
    @GrpcClient("shop")
    private PricingGrpc.PricingBlockingStub pricing;

    @GrpcClient("shop")
    private WarehouseGrpc.WarehouseBlockingStub warehouse;

    public String checkout(String customer, String item) {
        Basket basket = Basket.newBuilder().setCustomer(customer).addItems(item).build();
        long total = pricing.getQuote(basket).getTotalCents();
        Basket held = Basket.newBuilder().setCustomer(customer + total).addItems(item).build();
        return warehouse.reserve(held).getId();
    }
}
