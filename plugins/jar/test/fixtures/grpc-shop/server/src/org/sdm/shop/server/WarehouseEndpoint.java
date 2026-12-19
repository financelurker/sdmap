// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.sdm.shop.server;

import io.grpc.stub.StreamObserver;
import org.sdm.shop.api.Basket;
import org.sdm.shop.api.Reservation;
import org.sdm.shop.api.WarehouseGrpc;
import org.springframework.grpc.server.service.GrpcService;

@GrpcService
public class WarehouseEndpoint extends WarehouseGrpc.WarehouseImplBase {
    @Override
    public void reserve(Basket basket, StreamObserver<Reservation> reservations) {
        reservations.onNext(Reservation.newBuilder().setId(basket.getCustomer()).build());
        reservations.onCompleted();
    }
}
