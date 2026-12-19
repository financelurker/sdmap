// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.sdm.shop.client;

import io.grpc.ManagedChannel;
import org.sdm.shop.api.Basket;
import org.sdm.shop.api.PricingGrpc;
import org.springframework.stereotype.Service;

@Service
public class RefundService {
    private final PricingGrpc.PricingBlockingStub pricing;

    public RefundService(ManagedChannel shopChannel) {
        this.pricing = PricingGrpc.newBlockingStub(shopChannel);
    }

    public long refund(String customer, String item) {
        Basket basket = Basket.newBuilder().setCustomer(customer).addItems(item).build();
        return pricing.getQuote(basket).getTotalCents();
    }
}
