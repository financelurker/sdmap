// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.shop.client;

import io.sdmap.shop.api.Basket;
import io.sdmap.shop.api.PricingGrpc;

/** A plain client on a channel of GrpcChannels with a constant target. */
public class AuditClient {
    public long price(String customer, String item) {
        Basket basket = Basket.newBuilder().setCustomer(customer).addItems(item).build();
        return PricingGrpc.newBlockingStub(GrpcChannels.shop()).getQuote(basket).getTotalCents();
    }
}
