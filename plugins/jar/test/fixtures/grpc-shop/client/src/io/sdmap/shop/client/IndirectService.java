// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.shop.client;

import java.util.Optional;
import java.util.concurrent.CompletableFuture;
import java.util.function.Supplier;
import net.devh.boot.grpc.client.inject.GrpcClient;
import io.sdmap.shop.api.Basket;
import io.sdmap.shop.api.PricingGrpc;
import io.sdmap.shop.api.Quote;
import io.sdmap.shop.api.Reservation;
import io.sdmap.shop.api.WarehouseGrpc;
import org.springframework.stereotype.Service;

@Service
public class IndirectService {
    @GrpcClient("shop")
    private PricingGrpc.PricingBlockingStub pricing;

    @GrpcClient("shop")
    private WarehouseGrpc.WarehouseBlockingStub warehouse;

    public long byReference(Basket basket) {
        return Optional.of(basket).map(pricing::getQuote).map(Quote::getTotalCents).orElse(0L);
    }

    public long byLambda(Basket basket) {
        return Optional.of(basket).map(b -> pricing.getQuote(b)).map(Quote::getTotalCents).orElse(0L);
    }

    public CompletableFuture<Reservation> async(Basket basket) {
        return CompletableFuture.supplyAsync(() -> warehouse.reserve(basket));
    }

    public String withRetry(Basket basket) {
        return retry(() -> warehouse.reserve(basket)).getId();
    }

    private static <T> T retry(Supplier<T> call) {
        for (int i = 0; i < 2; i++) {
            try {
                return call.get();
            } catch (RuntimeException e) {
                // try again
            }
        }
        return call.get();
    }
}
