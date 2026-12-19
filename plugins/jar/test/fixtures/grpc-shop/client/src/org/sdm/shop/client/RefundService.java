// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.sdm.shop.client;

import io.grpc.ManagedChannel;
import org.sdm.shop.api.Basket;
import org.sdm.shop.api.PricingGrpc;
import org.springframework.beans.factory.annotation.Qualifier;
import org.springframework.stereotype.Service;

@Service
public class RefundService {
    private final PricingGrpc.PricingBlockingStub pricing;

    public RefundService(@Qualifier("shopChannel") ManagedChannel channel) {
        this.pricing = PricingGrpc.newBlockingStub(channel);
    }

    public long refund(String customer, String item) {
        Basket basket = Basket.newBuilder().setCustomer(customer).addItems(item).build();
        return pricing.getQuote(basket).getTotalCents();
    }
}
