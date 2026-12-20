// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.shop.server;

import io.grpc.stub.StreamObserver;
import io.sdmap.shop.api.Basket;
import io.sdmap.shop.api.PricingGrpc;
import io.sdmap.shop.api.Quote;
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
