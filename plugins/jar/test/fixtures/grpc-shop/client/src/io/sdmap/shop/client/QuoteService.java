// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.shop.client;

import io.grpc.ManagedChannel;
import io.sdmap.shop.api.Basket;
import io.sdmap.shop.api.PricingGrpc;
import org.springframework.stereotype.Service;

/** Gets one of three channels, without saying which. */
@Service
public class QuoteService {
    private final PricingGrpc.PricingBlockingStub pricing;

    public QuoteService(ManagedChannel channel) {
        this.pricing = PricingGrpc.newBlockingStub(channel);
    }

    public long quote(String customer, String item) {
        Basket basket = Basket.newBuilder().setCustomer(customer).addItems(item).build();
        return pricing.getQuote(basket).getTotalCents();
    }
}
