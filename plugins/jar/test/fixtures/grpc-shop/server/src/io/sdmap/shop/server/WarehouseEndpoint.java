// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.shop.server;

import io.grpc.stub.StreamObserver;
import io.sdmap.shop.api.Basket;
import io.sdmap.shop.api.Reservation;
import io.sdmap.shop.api.WarehouseGrpc;
import org.springframework.grpc.server.service.GrpcService;

@GrpcService
public class WarehouseEndpoint extends WarehouseGrpc.WarehouseImplBase {
    @Override
    public void reserve(Basket basket, StreamObserver<Reservation> reservations) {
        reservations.onNext(Reservation.newBuilder().setId(basket.getCustomer()).build());
        reservations.onCompleted();
    }
}
