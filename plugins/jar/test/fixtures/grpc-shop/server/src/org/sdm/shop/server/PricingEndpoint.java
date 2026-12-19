// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.sdm.shop.server;

import io.grpc.stub.StreamObserver;
import org.sdm.shop.api.Basket;
import org.sdm.shop.api.PricingGrpc;
import org.sdm.shop.api.Quote;
import org.springframework.grpc.server.service.GrpcService;

@GrpcService
public class PricingEndpoint extends PricingGrpc.PricingImplBase {
    private final TariffTable tariffs;

    public PricingEndpoint(TariffTable tariffs) {
        this.tariffs = tariffs;
    }

    @Override
    public void getQuote(Basket basket, StreamObserver<Quote> quotes) {
        long total = 0;
        for (String item : basket.getItemsList()) {
            total += tariffs.priceOf(item);
        }
        quotes.onNext(Quote.newBuilder().setTotalCents(total).build());
        quotes.onCompleted();
    }
}
